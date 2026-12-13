# 27. The browser extension and what it implies for trust

Five of the networks in Chapter 72 (Messenger, Instagram, Discord, X and Slack) have no way in for other apps, so Uplink signs in to them with a browser's own session. Doing that by hand means opening the site in a private window, copying a request out of the browser's developer tools, and pasting it into Uplink, on every device. The Uplink keys extension does it once, in the browser, for every device on the account. Google Messages' Google-account setup uses it too.

The extension is small, but it holds more than its size suggests, and the second half of this chapter is about what trusting it means.

## The shape

```
  Chrome (or Edge, Brave ...)                       each device of the account
  +----------------------------------+              +------------------------+
  | the sites, signed in as usual    |              | reads the slot back    |
  |  messenger, instagram, discord,  |              | as it reaches the relay|
  |  x, slack                        |              |   |                    |
  |       | cookies; Discord's and   |              |   v                    |
  |       | Slack's token from their |              | for each network not   |
  |       v own requests             |              | signed in here: switch |
  | Uplink keys (background worker)  |              | it on, hand the helper |
  |  signed in to the Uplink account |              | the cookies            |
  |  seals the sign-ins              |              +-----------^------------+
  +----------------|-----------------+                          |
                   |  one sealed blob per account               |
                   v                                            |
        Uplink relay hub: keeps the sealed slot, can't open it -+
```

The extension signs in to the person's Uplink account, watches for sign-ins to the listed networks in the same browser, seals them, and keeps them in one slot on the relay. Every device of the account reads that slot back when it connects and, for each network it isn't signed in to yet, switches that network's plugin on and signs in with the cookies: exactly what a pasted sign-in does. The same slot carries sign-ins made in the app on one device, for the others, and the plugins sync of Chapter 71.

## How it works

### Joining the account

The extension is, in effect, another device of the account. The person signs in to it with their Uplink username and password, and a texted code where the account has a verified number. Recovery words aren't offered, by design.

To get there, the extension reimplements the app's account cryptography in the browser, constant for constant, so that it derives the same keys the app does:[^1]

1. The password is stretched with Argon2id, as the app does, and proves itself to the relay so the relay hands over the account's password-sealed backup.
2. The backup is opened locally. It carries the account's seed and the identity's private key, the P-256 identity that all the account's devices share, and the secret from which the key the sign-ins are sealed with is derived.
3. The extension connects to the relay's hub as that identity, as a device of the account.

The password is used the moment it is typed and never kept.

Three checks are made on the way in:

- **The password's settings.** The relay says how to stretch the password. Anything weaker than the app's own settings (Argon2id with 64 MiB and 3 passes) is refused before any proof is sent.
- **The backup.** Its words must make the address of the account being signed in to, or it isn't taken.
- **The hub.** The sign-in is signed over the host the extension dialled as well as the hub's random number, so it is good at that host and nowhere else. A hub that doesn't offer this form is not signed in to. All of Uplink's relays offer it.

### Reading the sign-ins

The extension asks for three browser permissions and no more:

| Permission | Why |
|---|---|
| Cookies, for the listed networks' domains and Google's only | To read their sign-in cookies, including the ones marked httpOnly, which a page's own scripts can't see |
| Web requests | Discord and Slack keep their sign-in in a token sent with each request, not in a cookie |
| Storage | To hold its own session |

It reads nothing from other sites and nothing from the pages themselves. Discord and Slack need one of their pages opened after signing in, so the extension sees the token in a request. It takes a token only from a request that one of the network's own pages began.

It doesn't sync every cookie it can see, only those the helper for that network uses:

| Network | What is synced |
|---|---|
| Messenger, Instagram | The sign-in cookies, and the few others their helpers take |
| Discord | Its token, and no cookie |
| X | `auth_token`, `ct0` and `twid` |
| Slack | Its token, and `d`, `d-s` and `b` |

Messenger spans two sites, and its cookies are always taken from one of them, so one account's are never mixed with another's. A few seconds after a network's cookies change (a new sign-in, or the site rotating them), the extension seals and syncs again by itself, so a fresh sign-in reaches the other devices without a click.

Google Messages is set up apart. With the person's permission to run in Incognito, the extension opens a private window of its own on Google's sign-in, takes the Google sign-in from that window once the person has signed in, and closes it. It never reads the browser's own Google sign-in, and it keeps only the seven Google cookies the app needs. On the device, the person then chooses to use the Google sign-in from the browser, and taps the emoji Google Messages on the phone asks for; that last tap is Google's and can't be skipped.

### Sealing

The sign-ins are sealed with AES-256-GCM, under a key derived with HKDF from a secret held in the account's backup, which only the account's devices can open: a fresh 12-byte nonce, then the ciphertext and its tag. The relay keeps one sealed blob per account, keyed by the account's shared identity. Last writer wins, so the extension, and each device that shares a sign-in, reads the blob, merges its change, and writes it back.

Two rules keep that safe:

- **A blob that doesn't open is never written over.** Taking it for an empty one would wipe what the other devices put there.
- **Every write carries a counter**, sealed inside, one higher than any the writer has seen. The extension and the app each remember the highest they have met, and take nothing from a copy with a lower one. So a network a person stopped syncing doesn't come back because an old copy did.

> **Key idea.** The relay holds a sealed blob it can't open and can't forge, since AES-GCM is authenticated and the key comes from secrets the relay never has. The worst a relay can do is withhold the blob, or hand an old one to a device that has not yet seen a newer.

### What the extension keeps

| What | Where | For how long |
|---|---|---|
| The account's identity key and the seal key | In memory (the browser's session storage) | Until the browser closes |
| The same two keys, with "Stay signed in" on | On disk in the extension's own storage, which no page can read, sealed under a PIN | Until Sign out. The PIN is asked once each time the browser starts |
| Discord's and Slack's tokens | In memory only | Until the browser closes, or Sign out, or that network's Forget |
| A SHA-256 of each network's cookies | The extension's own storage | To notice when a sign-in changes, without keeping the cookies themselves |
| The highest counter seen on the blob | The extension's own storage | Until Sign out |
| The password, and the PIN | Nowhere | Used when typed and discarded |

The PIN is six characters or more, and letters count. It is stretched with the same Argon2id settings as the account's password, and the session is sealed with AES-256-GCM under the result.[^2]

Forget, on a network, stops it syncing until its Sync is pressed again. Signing out of the extension, or removing it, stops everything; the devices keep the sign-ins they already have until the person signs out of those networks in Uplink.

## What trusting it means

The extension is convenient because it concentrates things. It is worth being exact about what that concentration is.

### It is a device of the account

While signed in, the extension holds the account's identity key and the key that opens every synced sign-in. Anything that could read the extension's memory could connect to the relay as the account and open those sign-ins. That is the same power a stolen phone or computer of the account would give. Part Two's threat model applies to the browser exactly as it does to any other device.

> **Careful.** "Stay signed in" puts those keys on disk, sealed under the PIN. It saves typing a password after each browser restart, and a copy of the browser profile is then worth only as much as the PIN is hard to guess. A short one can be guessed by someone with the copy and patience, so choose a long one, with letters. On a shared or lightly protected computer, leave it off.

### A synced sign-in is the account on that network

The cookies the extension carries are full sessions on Messenger, Instagram, Discord, X and Slack. Anyone holding them can act as the person there, until the network expires them or the person signs out of the browser. Sealing protects them in transit and on the relay. It doesn't make them less powerful once opened on a device. Every device of the account holds every synced session.

### It reads what the browser already has

The extension adds no new exposure *to the networks*: it reads cookies the browser already holds, and they're used the way the sites use them. Any other extension in the same profile with cookie access to those domains could read them too. So the browser profile is the real boundary, and a profile with untrusted extensions in it is a weak place to keep these sign-ins, with or without Uplink's.

### It isn't in a store

The extension isn't in the Chrome Web Store yet. A person downloads a zip from Uplink's site and loads it unpacked in Developer mode. No store review stands between the build and the person, and there are no automatic updates: a fix arrives only when they load a new copy. Anyone with a version before 0.2.6 should download it again. Its relay is fixed when it is built, so someone running their own relay builds their own copy.

> **Not yet.** A Chrome Web Store listing is prepared but not published, and the build has a Firefox target that isn't offered. The documentation page offers version 0.2.6, built from the source as it stands.

### Who can see what

| Party | Sees |
|---|---|
| The networks | The same sign-in a browser uses, now from several devices |
| Uplink's relay | That an account keeps a sealed blob, its size, and when it changes. Not what is in it |
| The extension | The listed networks' sign-ins in this browser, and, while signed in, the account's identity and seal keys |
| Each device of the account | Every synced sign-in |
| Other extensions in the same profile | Whatever their own permissions allow. Cookie access to those domains reaches the same cookies |

> **Why it's built this way.** The alternative was asking people to copy a request from developer tools onto every phone and computer. That is easy to get wrong, and the copied text sits in clipboards and notes apps in the clear. The extension trades that for one more device on the account, whose keys live in memory, or on disk under a PIN, and one sealed blob on a relay that can't read it.

## In short

- The extension reads sign-ins to Messenger, Instagram, Discord, X and Slack in the browser (and a Google sign-in from a private window of its own), seals them with AES-256-GCM under a key only the account's devices can derive, and keeps them in one slot on the relay; every device of the account signs in from it.
- It joins the account with the username and password, reimplementing the app's account cryptography, and while signed in it holds the account's identity key and seal key: it is a device of the account.
- It asks only for cookie access to the listed domains, web requests (for Discord's and Slack's tokens) and storage, and syncs only the cookies each network's helper uses. Keys and tokens live in memory; with "Stay signed in", the keys are also on disk, sealed under a PIN asked at each browser start.
- It signs in only to a hub that takes a sign-in bound to its own host, and refuses weaker password settings than the app's.
- The relay can't read or forge the blob, and a device refuses a copy older than one it has seen.
- It is loaded unpacked, outside any store, with no automatic updates, and the browser profile it lives in is its real security boundary.

[^1]: The account's seed comes from its recovery words by BIP-39; the account key is secp256k1, the shared device identity P-256 by HKDF-SHA256; the password key is Argon2id. Part Two covers these keys. The extension's crypto is checked by tests against the same vectors, and was checked during development against the live relay, whose hub accepted the handshake.
[^2]: Version history and what each version keeps are in the extension's own notes in its repository. The extension's source is published under the MIT licence.
