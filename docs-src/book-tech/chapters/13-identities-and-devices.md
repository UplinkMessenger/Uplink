# 3. Identities, accounts and devices

"Who is this?" has three different answers in Uplink, and keeping them apart explains a great deal of how the app behaves. There is the **account**, which a person owns and can recover. There is the **identity**, the key the network knows them by. And there is the **device**, one copy of the app on one phone, computer or browser. One account has one identity, and that identity runs on several devices at once. This chapter takes each in turn, then follows what happens when a person adds a device.

## The shape of it

```
               12 recovery words  (the account itself)
                         |
                 BIP-39 seed (64 bytes)
          +--------------+---------------+-------------------+
          |              |               |                   |
   secp256k1 key    P-256 identity   "copies" key       backup seal key
   (BIP-32 path,    (HKDF, its own   (HKDF, its own     (HKDF)
    Ethereum's)      label)           label)
          |              |               |
   account address  identity's name   seals what the account's
   0x... (EIP-55)   32 hex digits,    own devices pass each other
   signs account    did:key:zDn...
   requests              |
                         +-- the same on every device of the account
                                 |
             +-------------------+-------------------+
          phone              computer             browser
       device names       device names         device names
```

| Layer | What it is | Same on every device? |
|---|---|---|
| Account | Twelve recovery words, the address they make, a username, a sealed backup on the relay | Yes |
| Identity | A P-256 key pair; its public half's hash is the name friends, relays and circles know | Yes |
| Device | One install, with names of its own for the relay, the account's device list and jobs that must run once | No |

> **Key idea.** The identity is the account's, not the device's. Two of your devices are, to every friend and every relay, the same person. Anything that must happen on exactly one device has to name that device some other way.

## The account

### Twelve words

An account begins as twelve words from the BIP-39 list: 128 bits from the system's secure random generator, with a 4-bit checksum, so a word copied wrong is caught. Twelve and not twenty-four, because 128 bits already matches the strength of the key they make, and every extra word written by hand is another chance to copy one wrong.[^1]

From the words comes a 64-byte seed (the standard BIP-39 stretching), and from the seed everything else:

- **The account's address**: the secp256k1 key at Ethereum's usual derivation path, and the address of that key, written with EIP-55's mixed-case checksum. The same words in any Ethereum wallet show the same address. Uplink doesn't use this address for money; it is the account's one public name, and its key signs requests the relay must treat as the account's own (listing a device, removing one).
- **The Uplink identity**: a P-256 key made from the seed by HKDF-SHA256 with a label of its own.
- **Other keys**, each from the seed by HKDF with a distinct label: the key that seals the backup, the key the account's devices seal copies of conversations to each other with, the key that seals synced sign-ins.

> **Note.** The built-in wallet is the *next* address made from the same words, the second account in any wallet app. It is deliberately a different address from the account's. Part Six covers it.

### One identity from two sources

The identity is usually the words' own. But an install that already had a key before its person made an account (an Android phone that had been texting friends with encryption, say) keeps that key, so nobody who already knows it has to add it again. The account then carries it in its sealed backup. The two cases are recorded as "seed" and "bound".

### The backup, and the password

The relay keeps one thing that matters for recovery: a **backup** holding the identity, the words and the profile. It is sealed twice with AES-256-GCM, so that either key opens it:

| Copy | Sealed with | Opens it |
|---|---|---|
| Password copy | A key from the password, stretched by Argon2id (64 MiB, 3 passes, 1 lane, 16-byte salt) | Signing in with username and password |
| Seed copy | A key from the seed by HKDF | Signing in with the twelve words |

The password is stretched on the device. The relay hands over the password's sealed copy only to a sign-in that proves it knows the password, so nobody can take the copy away and guess at it offline. The relay names the stretching settings and the salt; a device refuses settings weaker than the ones in the table before it sends any proof. The relay can open neither copy.[^2]

> **Tip.** Since 2026-11-30 sign-up asks only for a username. The account is sealed under a long random password the device makes and doesn't keep; until the person sets a real password in Settings, the only way into the account on another device is the twelve words, or scanning a code with a phone already signed in.

### Signing in

Signing in, by username and password (with a texted code where the account has a verified number) or by the words, opens the backup. Then the device:

1. Gets a fresh device number for the account and lists itself under it.
2. Keeps the words and the password's key in its secret store.
3. Replaces its own identity with the account's.
4. Puts the profile, friends and circles from the backup in place.
5. Starts the app again from nothing, so nothing continues as the install it was.

> **Careful.** Step 3 is the point of no return: from the moment the new identity is written, the old one is gone. The order is chosen so nothing after it can fail halfway and leave the install between two identities. An iPhone can't restart itself, so there the person is asked to.

## The identity

The identity is a P-256 key pair. Its public half, 33 bytes compressed, is what friends hold and what the relay checks signatures against. Its **name** is the first 16 bytes of the SHA-256 of that public key, written as 32 hex digits: this is the "hub id", the name a relay and every friend's app know the account by, and the 16 bytes at the start of every packet.

The same key can be written as a W3C `did:key` (every P-256 one starts `did:key:zDn`), which is how Uplink's signed statements name an account: a short text, signed with the identity key, that anyone can paste elsewhere to prove an account is theirs and check with standard tools.[^3]

> **Why it's built this way.** A name made from a key needs no directory to be trusted. A relay can say "this name is @maya", but it can't swap Maya's key for another without her name changing too, and friends hold her key, not her name.

## Devices

### Why the hub id is not per device

Every device signed in to an account holds the same identity key, so every device signs in to the relay under the same hub id. The relay therefore allows several connections under one name: each device says which device it is when it signs in, a new connection from the same device replaces the old one, and up to eight devices may be connected under one name at once (a ninth replaces the one connected longest). What is sent to the name goes to each of them.

This was learnt the practical way: a feature once chose "the device that answers" by hub id, and on a person with two Macs, both answered every question.[^4]

### A device's own names

So a device needs names of its own, and it has three, each for a different job:

| Name | Made | Kept | Used for |
|---|---|---|---|
| **Hub device name** | 16 random bytes, the first time the network starts | With the app's choices | Said to the relay at sign-in so it can tell connections apart and say which device sent a packet to the account's own name; names the device for forward secrecy and the Direct network |
| **Account device number** | 16 random bytes, new at every sign-in to the account | With the app's choices | The account's list of devices ("Signed in on these devices"), and removing one |
| **Secret-store device id** | 16 random bytes, the first time a feature asks | In the device's secret store (Keychain, Android Keystore), which no other device holds and no backup carries | Anything that must run on exactly one device |

> **Careful.** The app's choices can travel: a phone restored from another phone's backup brings them along. So the hub device name has a safeguard. If the choices say a Direct node was made here but the secret store holds no node key (keys never come with a backup), the device knows it was restored, makes itself a new name, and tells friends for a while which device it replaced, so their apps don't take it for a device added.

### The account's list, and removing a device

Each device lists itself under the account, signed by the account's key. From any device, Settings can remove another. The removal is signed with the account key (an EIP-191 signature over the list, naming the device), so a relay can't invent one. When the removed device next connects, the relay hands it that signed proof, and:

- A device of its own (an iPhone, a computer, a browser) deletes everything of the account it keeps.
- An Android phone, or a computer that took on its phone's identity before 0.13.62, forgets the account's words and keys but keeps the phone's texts, which were never the account's.

Either way the keys go at once, not when the app is next closed. The device forgets the key its account's devices seal copies with, the key of the synced lists and the built-in wallet's key, and leaves the account's own room. A device of its own also lets go of My files: a transfer under way stops, and a synced folder is no longer followed.

> **Careful.** Removing a device doesn't change the account's keys. A copy somebody made of them beforehand still works. For a device that was lost or stolen, remove it and then start over with new keys; Uplink says so beside the button.

A removal signed before the device last joined is an old one replayed and is ignored, with ten minutes' allowance for clocks. A device the relay simply doesn't know, with nothing signed to say it was removed, deletes nothing: Settings says so and offers to sign in again.

### A device that isn't on the list

Because every device holds the words and the identity key, someone who copies a device once could sign in as one more device of the identity. The account's own devices watch for this. Each device offers fresh forward-secrecy keys to the others every six hours as it talks, labelled with its hub device name; a device heard offering keys that isn't on the account's list (and isn't the computer linked to this phone, or one the person has marked as theirs) gets a warning.

> **Not yet.** A copied device that never sends anything to the account's own devices offers them no keys and is never seen this way. Only the relay knows every device signed in under an identity. Starting over with new keys, the remedy when a device has been copied, is covered in Part Two.

## Adding a device

There are two ways a device becomes part of an account today. A third link, between a computer and an Android phone, is often taken for one but isn't: it brings the phone's texts and nothing else. The table sets them side by side, with the older way some computers still carry.

| Way | From | What crosses | Over |
|---|---|---|---|
| Sign in | Any device | Nothing from another device; the backup comes from the relay | The relay |
| Scan to sign in | A phone already signed in | The recovery words | A one-time room on the relay, sealed |
| Link a phone to a computer | An Android phone | Texts on request; nothing of the account | The local network or the relay, sealed |
| Take on the phone's identity (computers paired before 0.13.62) | A paired Android phone | The identity key, friends, conversations, the copies key | The pairing's own link |

### Scan to sign in

A new device shows a code holding a public key made for this one sign-in, 32 random bytes and the address of its relay, and nothing of any account.

1. The phone scans it. Both join a room on the relay whose name and token are made from the secret, so nobody else can find it.
2. The phone makes its own one-time key pair. Both derive a shared key by ECDH and HKDF, salted with the secret and bound to both public keys.
3. Both show six digits made from that key; a different key on either side shows different digits. The new device also proves it holds the key.
4. The phone asks for its own lock, then sends the words, sealed, once. The new device takes one answer and leaves.
5. The new device signs in with the words as if they had been typed.

Each side gives up two minutes after it began. Nothing is logged or kept by the relay; a room's packets are passed on, not stored.

### Linking a phone to a computer

A computer stands on its own. It has its own identity, account, friends, circles and chats whether or not a phone is linked. Linking, or pairing, is an optional extra with a different job: it puts an Android phone's *texts* on the computer. The phone remains the only thing that texts; the computer asks it.

```
   Computer                                   Phone
   shows QR: one-time public key,             scans (camera or paste)
   16-byte secret, its name, how to   ---->   asks "Pair with ...?"
   connect, relay address                     makes its own key pair
        |                                          |
        +----------- connect: LAN first, ----------+
        |            then relay                    |
   P-256 ECDH + HKDF salted with both keys, the secret mixed in
        |                                          |
   six digits on both screens  <-- "They match" -->
        |                                          |
   pairing key kept (Keychain)          pairing key kept (Keystore)
```

After pairing, every connection starts with a hello each way carrying a fresh random number and a throwaway public key. The connection's two keys, one per direction, come from the pairing key, both random numbers and what the throwaway keys agree on. Every frame is AES-256-GCM with a counter as its nonce, never sent: a frame repeated, dropped, reordered or changed doesn't open and the connection ends. Since 2026-12-06 each connection also derives the key the *next* connection will use, so a copy of an old key stops working once the real computer has connected again.[^5]

The computer looks for the phone on the local network first (the phone announces itself; the computer finds it by Bonjour on a Mac, or by an address typed in), and through the relay only when that fails, trying the local network again every fifteen seconds. Through the relay, the two meet on a channel made from the pairing key; the relay keeps only the channel, the token's hash and the day it was last used, keeps no frames, queues nothing and drops a channel unused for ninety days.

> **Architecture.** A computer with a phone linked is just another answerer behind the screens (chapter one of this part). Each request goes to the side that keeps the thing: a conversation of the computer's own, or an `@username`, to its own store; a phone conversation or a number, as a sealed message, to the phone. Lists are both together, and go on without the texts when the phone can't be reached. The phone runs a foreground service while paired so Android doesn't stop it, and what the computer has read of the phone's is cached on it, sealed under a key made from the pairing key.

### The same person on both

Linking takes nothing of the phone's over and moves nothing. Being the same person on the computer and the phone is the account's job: sign both in to one Uplink account, and chats, friends and circles are the same on each. Once a phone is linked, the computer asks it which account it is on, and Settings › Your phone says whether that is this computer's account too. If it is another one, it offers to sign the computer in to it, by the ordinary sign-in. Texts come through either way.

Computers paired before 0.13.62 worked differently. The phone handed over, across the pairing's link, its identity key, its friends by username and the conversations with them, its profile, and the key the account's devices seal copies with. Such a computer is left as it was: it is on the relay as one more device of that identity, so friends reach it with the phone switched off, and its texts are still the phone's.

## Keeping devices in step: the account's own room

Several devices of one identity must see the same conversations. Each device sends its account's other devices a **copy** of every message it writes or receives with friends by username, read marks as they are read, and on start-up asks what it has missed. These travel as envelopes to the account's own name, sealed with the copies key, which every device signed in to the account holds and nobody else does.

That worked while all of an account's devices used one relay. Since devices began moving to the relay nearest to them, a phone and its computer are seldom on the same one, and a relay hands what an account sends itself only to that account's devices connected to *that* relay. So the account's devices now also meet in a room of their own.

```
   Phone (relay A)                                 Computer (relay B)
        |  copy, read mark, "what did I miss?"           ^
        +--> to own name on relay A  (B never sees it)    |
        |                                                 |
        +--> own room  ===== rooms are kept in one =====> own room
             (kept a month)      place for all of
                                 Uplink's relays
```

The room's name and token are made from the copies key and the account's public key, so only the account's devices can find it, and the relay lets into it, and keeps what is sent there from, only connections signed in as that account. What is marked to be kept stays a month; a device joining asks for what was kept since the last time it was handed everything. Each frame carries the name of the device that sent it, and a device that comes into the room says so, so the others learn the account has another device.[^6]

The same spread across relays matters to friends. An account's signed record of where it lives names the relay of the device that made it first, then the relays its other devices are on, up to three in all. The devices tell each other theirs. So a friend's relay takes what any of them sends, not only what comes from the one that signed last.

> **Not yet.** Devices split between Uplink's relays and a self-hosted relay keep their rooms in two places, and still don't meet. Part Three covers devices in sync in detail.

## In short

- The account is twelve BIP-39 words; from their seed come the account's Ethereum-style address, the P-256 identity, and every other account key.
- The relay keeps a backup sealed twice (password via Argon2id, and the seed), and can open neither.
- The identity's name, the hub id, is a hash of its public key and is the same on every device: it names the account, not a device.
- A device names itself three ways: a hub device name, an account device number, and an id in its secret store for anything that must run on exactly one device.
- Devices are added by signing in or by scanning a code. Linking an Android phone to a computer adds the phone's texts and nothing else: the computer keeps its own identity. An account's devices stay in step through copies sent to the account's own name and its private room.

[^1]: An attacker's best attack on the secp256k1 key is about 2^128 work either way, so more words would add burden without strength.
[^2]: The how-accounts-work page in the user docs puts it plainly: the server keeps your username and the sealed backup, and never sees your words, your password or your messages.
[^3]: The proof format is documented for outside checkers: ECDSA P-256 with SHA-256 over a fixed header, the DID, the time and the statement, up to 280 characters.
[^4]: The fix, a per-device id kept in each device's own keychain, went out in 0.12.93.
[^5]: The next key is made from this connection's key, what the two throwaway keys agree on, and both random numbers, so only the two ends of the connection can make it.
[^6]: The room design shipped in 0.13.39 (2026-12-07). Each device remembers up to eight of its account's devices heard in the room, as many as a relay holds under one name at once, each for sixty days after it was last heard.
