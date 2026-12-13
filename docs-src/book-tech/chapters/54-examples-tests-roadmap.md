# 20. Worked examples, how it is tested, and what's next

The previous chapters described the pieces. This one puts them together: a bot that posts, a community embedded in another app with cards that open that app, and a keeper that keeps a space healthy. It then covers how four independent libraries are kept in agreement with each other and with the app, and closes with an honest line between what has shipped and what is still planned.

## The shape of a real deployment

```
    owner's key (offline)
          |  signs, once: "bot is an admin", "leaders are members",
          |                "newcomers comment"
          v
  +----------------+     sealed packets     +-------------------------+
  | your server    | <--------------------> |  relay's hub            |
  |  bot key       |                        |   feed space's room     |
  |  posts cards   |                        |   lobby space's room    |
  |  keeper        |                        +-----^-------------^-----+
  +----------------+                              |             |
                                                  |             |
                         +------------------------+--+   +------+--------+
                         | your app / site           |   | Uplink app    |
                         |  <uplink-chat mode=feed>  |   | (same link,   |
                         |  each visitor's own key   |   |  same spaces) |
                         +---------------------------+   +---------------+
```

> **Architecture.** Your server never sits between your users and their messages. It is one participant among many, with a key whose powers the owner granted, and it can be replaced or revoked by a single signed roster. Users' browsers talk to the relay directly.

## Example 1: a bot that posts

The simplest useful program: a key, a space, a connection, and messages.

### With no code at all

The command line makes the space and its owner key, then sends, tails and moderates from a shell.

```
uplink new "Acme Lobby" --key-file acme.key   # the key, in a file only you can read
export UPLINK_SPACE=...         # the link it prints
export UPLINK_KEY=...           # the key in acme.key, or give --key-file each time
uplink send "Welcome!"
uplink tail                     # the chat as JSON lines, held then live
uplink role <id> moderator      # also ban, unban, remove, mute, delete
```

Because `tail` prints one JSON object per line, anything that reads lines can follow a space: a log shipper, a search index, a script that watches for a product's name.

The key comes from `--key-file` or `UPLINK_KEY`. `--key` with the key itself still works, but warns, since it leaves the key in the shell's history. Between runs the command line keeps the space's newest signed roster beside the key file, or in the folder given with `--state`, so a change of roles starts from the last one even where the relay no longer has it.

### In a program

A bot is the same steps in a library. In outline:

1. Load the bot's key from a secret, and the space from its link.
2. Connect to the hub under a device name of its own.
3. Open the space's chat under the name it writes as. The library joins, greets, and asks for history.
4. Listen for events (messages, hellos, roster changes, a close) and act.

```
const keys  = Keys.fromHex(process.env.UPLINK_KEY);
const space = Space.fromLink(process.env.UPLINK_SPACE);
const hub   = await Hub.connect('wss://satellite.im/hub', keys, 'lobby-bot');
const chat  = await SpaceChat.open(hub, space, 'Acme');
chat.on(async (e) => {
  if (e.type === 'message' && e.message.text === '!rules')
    await chat.send('Be kind. No spam.', { replyTo: e.message.id });
});
```

The same program reads almost line for line in Rust, Go and Dart.[^1]

> **Tip.** Everyone present says hello to each newcomer, and a newcomer says hello again each time it rejoins. If a bot greets people, it should remember whom it has greeted, or it will welcome the same person every time they reload the page.

> **Careful.** Go listeners run on the connection's own goroutine, so a Go bot should send from a goroutine of its own rather than block the listener.

## Example 2: a community inside your app, with cards

Take a trading desk as the example, though the pattern is general: a shop with order updates, a game with match results, a marketplace with listings. The desk wants paid channels where its analysts post trades and members discuss each one underneath, inside its own app, with each trade one tap away from the trade screen.

### Set it up once

1. **Make the owner key and the spaces** on a trusted machine: a feed space for posts, and a lobby space where everyone talks.
2. **Shape the feed's roster** with the owner's key: a Commenter role (invite, comment) as the newcomer role; the analysts as Members. Uplink Admin does this with "Comments only", and is the one to use where members will also read in the Uplink app, since the app reads only rosters in the form Uplink Admin writes.
3. **Make the desk's server key an admin** with the owner's key, then put the owner's key away. Set the automod's rules while you are there.
4. **Run a keeper** for each space on the server, so newcomers always find the roster and the history.

### Post each trade as a card

When an analyst opens a position, the server posts it with a card:

```
await chat.send('New position', { embeds: [{
  kind: 'trade',
  title: 'Long BTC-PERP',
  link: 'https://trade.example.com/t/42',       // a link the app claims
  color: '#22aa66',
  fields:  [{ name: 'Entry', value: '64,200' }, { name: 'Stop', value: '63,100' }],
  actions: [{ label: 'Open trade', id: 'open',
              link: 'https://trade.example.com/t/42/open' }],
  data: { trade: 42 },                          // for the app's own screens
}]});
```

An analyst can post from the desk's own interface too, if the desk gives each analyst a key of their own and a Member role; posting "on behalf of" an analyst from the server key works as well, under the analyst's display name, but every reader will see the server's id as the writer, since it is the server's key that signed it.

### Open it in place

Inside the desk's web app, the feed is the web component in `feed` mode, and the page cancels `uplink-embed` for cards of kind `trade`, opening its own trade screen from the card's data and the button's id. Members using the Uplink app see the same cards; a tap there hands the `https://` link to the system, which opens the desk's mobile app where it is installed (it claims the link as a universal link or App Link) and its website where it is not.

```
  card tapped
     |
     +-- inside the desk's web app ---> uplink-embed, preventDefault
     |                                   -> trade screen, from kind + data
     |
     +-- in the Uplink app ------------> system opens the https link
                                         -> desk's mobile app if installed
                                         -> desk's site otherwise
```

> **Key idea.** Kind and data are for your screens; the link is for everywhere else. Design cards so the link alone is a good experience, and the data makes it better where your code is in control.

Members can comment from the Uplink app too (since 0.13.60): in a post's thread the app gives them its full box, and in the chat itself it says they can reply in threads and not post.

> **Note.** What members write in the app carries the app's own signature, which the SDK doesn't read yet. The web component shows it like any other message, but an owner's, admin's or moderator's tag on it reads "unverified".

### What the trading desk does not get

It is worth being plain about the limits. Everyone with a space's link can read it, so a paid channel's privacy rests on keeping its link to paying members; once shared, it cannot be withdrawn, only replaced with a new space. Uplink also has paid circles enforced on chain, which Part Six covers; the SDK does not reach circles yet.

## Example 3: keeping a space

A space with no one in it is still readable from the relay's kept packets, but its roster can scroll out of them and history requests go unanswered. A keeper is a long-running participant that:

1. connects, opens the space, waits for the history to settle, and announces the roster;
2. answers newcomers' history requests, as any member present does;
3. says the same signed roster again after every 150 messages, edits or deletions, or every six hours;
4. reconnects when the connection drops, waiting 1 second, then doubling up to 60.

```
UPLINK_SPACE=... uplink keep --key-file acme.key
```

The SDK's guide to a global chat includes a service unit for running it under the system's service manager.[^2]

> **Tip.** Any member's key can run a keeper, since re-announcing the same signed roster needs no standing. Only the owner or an admin can change the roster, though, so a keeper that also moderates runs under the bot's admin key.

## How the libraries are kept honest

Four libraries written natively in four languages will drift unless something stops them. The SDK uses three layers of checks.

### 1. Test vectors

Files of fixed inputs and exact outputs. The main one is written by the Rust core from constant seeds so it comes out the same every time. A second lists what every library must refuse, and a third what the automod must answer. Every library has tests that read all three; what it writes must match byte for byte.

| Vector | What it pins |
|---|---|
| Keys and ids | Two fixed secrets, their public keys and ids |
| Conversation key | The ECDH and HKDF-SHA256 key two installs share |
| Derived key | One HMAC-SHA256 derivation under a label |
| Signature | A deterministic ECDSA signature over fixed bytes |
| Sign-in | The v1 and v2 messages a hub sign-in signs |
| Space | A fixed space's link, rooms, tokens, key and read-only room |
| Seal | A fixed message sealed under a fixed nonce, including non-ASCII text |
| Roster | A signed roster with a ban and an admin grant |
| Signed packets | Messages, edits, deletions and kicks signed for one room, and which are read |
| Rosters, form 2 | Rosters that name their space and epoch, signed by the owner and by an admin |
| Reading | JSON that is, or is not, a roster, a message or a card's link |
| Comment | A feed's roster, what each kind of member may write, and which of six messages every library must accept or drop |
| Embeds | Cards as written and as every reader must read them, including what must be cut or left off |
| Refusals | Keys, points, signatures, sealed and signed packets that are bent, cut or the wrong length; and which roster takes another's place |
| Automod | What becomes of each of a list of messages and names, and the signed rules and approvals |

> **Why it's built this way.** `PROTOCOL.md` says the rules in words, and the vectors make them exact. Together they make the protocol a document, not an implementation. A fifth library, or a re-implementation inside another product, has a precise target to hit.

### 2. Live tests against a real relay

With a relay running locally, each library's live tests run end to end: two installs talk in a space, a latecomer catches up on history, a ban holds, and the TypeScript, Go and Dart libraries each hear messages written by the Rust core. The web component's browser test drives a real Chrome: the repository's dashboard makes a space, two visitors talk, reply, edit and delete while the owner sets who writes, bans and posts; a card's clicks reach the page; in a feed a leader posts while a newcomer may only comment; the automod refuses and holds, and the dashboard lets a message through.

All of it runs on every push to the repository, on a relay the run starts itself, along with a check that the vectors are exactly what the Rust core writes and that the Rust, TypeScript and Go libraries reach no code with a known vulnerability. The run holds no secret and cannot write to the repository.

### 3. The app and the docs

The vectors were checked against the Uplink app's own code when they were made, signatures included, and the app's reading of cards and its automod are held to the SDK's vectors in the app's own tests.[^3] Another test puts the app and the TypeScript library in one space with the automod on. Signed packets and form 2 rosters are newer than the app's code, which does not follow them yet. Every example in the developer docs is a piece of a file that is compiled against the libraries before the docs are published, so what a developer copies builds.

## Shipped and planned

| Area | State |
|---|---|
| Core protocol in Rust: identity, hub sign-in, rooms, a space's seed to room, token and key, its chat and roles | Shipped |
| Test vectors shared by every language, checked against the app's own | Shipped |
| Headless libraries for Rust, TypeScript, Go and Dart, each held to the vectors and to the Rust core on a live relay | Shipped |
| Global chat: a space owned by a platform's key, with signed roles for moderators, plus the command line's keeper | Shipped |
| Signed messages, edits, deletions and kicks; rosters that name their space; the v2 sign-in | Shipped in every library and the web component; the app signs in a form of its own, and reads form 2 rosters only in a circle's space opened to websites |
| The automod, alike in every library, the web component and the app | Shipped |
| Web component, hosted at satellite.im/sdk, and Uplink Admin, at satellite.im/app/admin and as a download | Shipped |
| Cards in messages, in every library, the web component and the app | Shipped |
| Leader's feed (`comment` permission, `feed` mode) | Shipped in the SDK, the web component and the app |
| API documentation with examples in each language | Shipped, growing with each feature |
| A local model's second look at what the automod holds, from the SDK | Planned; the app has one |
| A circle's spaces as one object, opened from its invite | Planned |
| UI kits for Flutter, React Native, iOS and Android that match the app | Planned |
| Calls, files and direct messages | Planned |
| A circle's texting space opened to websites, for the web component | Shipped in the app since 0.13.65 |
| Releases on crates.io and pub.dev, and a tagged Go module | Shipped |
| Releases on npm | Planned; today the TypeScript packages are built from the repository |
| All of the app's major features through the APIs | Planned |

> **Not yet.** The repository describes itself as early work built in the open. Version numbers begin with 0.1, and public names may still change; the docs' build checks every example against the libraries precisely so that such changes are caught.

## In short

- A deployment is the owner's key kept offline, a server key made admin that posts and keeps, and users' own keys in their browsers or the app, all talking to the relay directly.
- A bot is four steps: load a key, connect, open the space, react to events. The command line does it with no code.
- To embed a community with cards, post cards with both a link your app claims and data for your own screens, and cancel `uplink-embed` where your page is in control.
- Libraries stay in agreement through one written protocol, shared test vectors, live tests on a real relay (including a browser test), and docs whose examples are compiled.
- Spaces, signed chat, roles, the automod, cards and the web pieces have shipped, with packages for Rust, Go and Dart; npm, checking the app's own signatures, whole circles, UI kits, calls, files and direct messages are still to come.

[^1]: The SDK's docs show each example in all four languages, with a picker; the guide "A global chat for your platform" walks through this bot in full.
[^2]: The same guide covers why a keeper matters in a busy space.
[^3]: The SDK's vectors note names a test in the app that checks the whole vectors file; at the time of writing, the app's tests include the card and automod vectors but that whole-file test was not found in the app's repository.
