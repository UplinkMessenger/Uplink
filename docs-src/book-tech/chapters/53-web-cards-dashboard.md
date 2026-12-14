# 19. On a page: the web component, cards and Uplink Admin

The libraries are for programs. Most communities, though, live on web pages and inside other apps. This chapter covers the three pieces built for that: a web component that puts a space's chat on any page with one tag, cards that let an app put its own things (a trade, an order, a match) into messages, and Uplink Admin, an app for whoever runs the space.

## The shape of it

```
   your web page                                         Uplink app
  +--------------------------------------+               (phones, computers)
  |  <uplink-chat space="...link...">     |                      ^
  |  +--------------------------------+  |                      |
  |  | shadow DOM: list, threads,     |  |                      |
  |  | composer, cards                |  |                      |
  |  +--------------------------------+  |                      |
  |  | TypeScript library:            |  |                      |
  |  |  visitor's key (site storage)  |  |                      |
  |  |  sign, seal / open, check      |  |                      |
  |  |  the roster and the automod    |  |                      |
  |  +---------------+----------------+  |                      |
  +------------------|-------------------+                      |
                     | WebSocket: sealed packets only           |
                     v                                          |
              relay's hub  <------- same room, same key --------+
```

> **Architecture.** The web component is the TypeScript library with a face. It is not a client for some Uplink web API: each visitor's browser is a full participant in the space, holding its own key, signing, sealing and opening every message itself, and checking every signature and roster. People in the Uplink app who have the same link are in the same chat.

## The web component

### Two lines

```
<script src="https://satellite.im/sdk/uplink-chat-<version>-<hash>.js"
        integrity="sha384-..." crossorigin="anonymous" defer></script>
<uplink-chat space="https://satellite.im/join/#..."></uplink-chat>
```

The first line is pinned. It names one version of the script and that file's SHA-384 hash, so a visitor's browser runs that file or nothing, whatever the server it comes from is later made to send. The docs' page "Chat on a web page" has the line with today's version and hash to copy; to move to a newer version, take it from there again. `https://satellite.im/sdk/uplink-chat.js`, with no hash, is always the newest, and leaves the page trusting whoever can change that file.

The element draws itself inside a shadow DOM, so the page's styles do not leak in, and fills whatever height the page gives it. A bundler can import it as a package instead of using the hosted script.

### Attributes

| Attribute | Meaning |
|---|---|
| `space` | The space's link. Required |
| `name` | A name to write under, for a page that already knows its visitor. Skips the step where they pick one |
| `hub` | A relay's hub, where it is not the one the link names or Uplink's own |
| `mode` | `chat` (the default); `feed`, each message a post with its comments a click away; `live`, one line a message, as beside a stream |
| `theme` | `auto` (follow the visitor's system, the default), `dark` or `light` |
| `header` | `off` leaves out the bar with the space's name, who is here and "Open in Uplink" |

Every colour, the corner radii and the font are custom properties the page can set, and role colours from the roster show on names, with owners, admins and moderators tagged. A tag says more than a name does, so it is honest about its proof: on a message its writer signed it reads "Owner"; on one that carries no signature the SDK reads, as with most written in the Uplink app, it reads "Owner · unverified", since who wrote it is then the relay's word. Signed and unsigned messages never share one name line.

### Events

| Event | When | Carries |
|---|---|---|
| `uplink-ready` | Signed in and the chat is open | The visitor's id and the space's name |
| `uplink-message` | A message from someone else arrives, new or caught up | The message |
| `uplink-error` | Connecting or sending failed | What went wrong |
| `uplink-embed` | A card, or one of its buttons, is clicked | The message, the card, its index, the button (or none) and the link that would open |

From script, a page can also send as the visitor, hand in a key of its own (the element never gives a key back), reach the underlying chat object for anything else the library can do, or reconnect.

### Where the sealing happens

Everything cryptographic runs in the visitor's browser:

1. **The key.** The first time a visitor comes, their browser generates a P-256 key and keeps its secret in that site's local storage, so they come back as the same person. That is what makes a ban hold on them and keeps their messages theirs to edit.
2. **Signing in.** The browser signs the hub's challenge with that key, under a device name made from the site's host and a short random mark for the tab.
3. **Signing and sealing.** Each message is signed with the visitor's key, then sealed with the space's key, derived from the link in the page, before it leaves the browser. Messages from others are opened, and their signatures checked, in the browser.
4. **The roster.** The browser checks every roster's signatures against the owner in the link, and keeps the newest signed one in local storage. A visitor who comes back starts from it, so somebody since removed as an admin cannot pass as one. A first-time visitor has nothing to start from until the owner's roster is heard, as the last chapter says.
5. **The automod.** The browser reads each message by the space's rules before it shows it, and the visitor's own before it sends it.

> **Tip.** A site with its own accounts can hand the element the key each user should write as, instead of letting the browser make one. Keep those keys per user, on the user's side; a server holding everyone's keys can write as anyone.

> **Careful.** The link is in the page, so anyone who can read the page can read the chat. That is what a public site chat is for. Also remember who you are trusting: the sealing is only as good as the script doing it. A page that loads the script without its hash trusts whoever serves it; one with the pinned line, or its own build, runs only the file it chose. And a key kept in a site's local storage can be read by any script running on that site, so put the chat on pages whose scripts you trust, and never hand in somebody's Uplink account key.

### What a visitor sees

Before first writing, a visitor picks a name (up to 40 characters), unless the page gave one. Threads open over the list with a way back, in every mode but `live`. In a feed every message is a post and its thread is its comments; someone who may only comment sees "Open a post's comments to join in" in place of the box. Up to 300 messages are drawn at first, with "Show earlier" for more. If the connection drops the element retries, waiting longer each time up to 30 seconds; if it was replaced by the same key elsewhere (close code 4409), it stops and says so; if the visitor is removed or banned, it says that. A message the automod would block is refused with the reason, and one it holds is marked "Held for review" for its writer alone.

> **Not yet.** The web component draws none of Chapter 21's newer features. A reply under a comment shows in its post's thread as one more comment, as in the app, and reactions, pins and a group's channels aren't shown, though the library beneath has them all and a page can reach them through the chat object. It takes a space by its link, so it can't open a members-only space, which has none.

## Cards in messages

A **card** is something an app puts under a message: a trade, an order, a match, a listing. It has a title, a few lines, facts in a row, buttons, an accent colour, a link, and data of the app's own. A trading desk's channel posts a trade as a card, and a tap opens that trade in the trading app; a shop posts an order; a game posts a match.

### What a card holds

```
  +--- accent -------------------------------------------+
  |  trade.example                (the link's host)       |
  |  Long BTC-PERP                (title)                 |
  |  Swing entry on the 4h retest (words)                 |
  |                                                       |
  |  Entry      Stop       Target (facts: name, value)    |
  |  64,200     63,100     66,000                         |
  |                                                       |
  |  [ Open trade ]  [ Chart ]    (buttons)               |
  |  Pro signals                  (footer)                |
  +-------------------------------------------------------+
     + the app's own data, sealed with it, never shown
```

| Part | Rule |
|---|---|
| Kind | The app's own word for what it is: lowercase letters, digits and `_ . -`, starting with a letter or digit, 32 at most. Anything else reads as `card` |
| Title | 120 characters at most |
| Words | 1,000 characters at most |
| Footer | 120 characters at most |
| Link | `https://` and a host with no `@` in it, 1,024 characters at most, with no spaces, backslashes, control or invisible format characters |
| Accent | `#rrggbb` |
| Facts | Up to **8**, each a name (40 characters) and a value (200). A fact with no value is left off |
| Buttons | Up to **3**, each a label (40 characters) and an `https://` link, an id the app acts on (letters, digits and `_ . : -`, 64 at most), or both |
| Data | A JSON object of **2,048 bytes** at most, written compactly, read back exactly as sent |
| A message | Up to **4** cards; with cards the words may be empty |

A card needs at least a title, words, a fact or a link to count. Text is trimmed and cut where too long, as a message's is.

> **Key idea.** Nothing on a card can start a program on the reader's device by itself. Links are `https://` only and handed to the system; there are no custom URL schemes, no scripts and no markup. The web component writes the host on the card and on any button that opens a link, since the words are the writer's and the host is where the click goes. An app's own data rides along sealed, but the reader's app never interprets it.

### Strict on the way out, forgiving on the way in

Every library and the app read a card by the same rules, and the test vectors pin them. Writers are held to a stricter standard than readers:

- **Sending**, a library refuses anything a reader would silently drop (a link that is not `https://`, a colour that is not `#rrggbb`, a button with neither link nor id, data too large, a bad kind) with a reason, so the developer hears of it rather than readers quietly seeing less. A message too big for one packet is refused too, as is one whose words, or whose cards' words, the automod would block.
- **Reading**, a device keeps what is valid and leaves off the rest: the first 8 facts with values, the first 3 buttons with a label and a link or id, the first 4 cards that read as cards.

There is also a check-only call, for a server that builds cards from what a person typed.

### Readers that don't know cards

A message with cards carries its words in a separate field, and puts in its ordinary text field one line per card (its title or kind, and its link) followed by the words. An older build of the app, which knows nothing of cards, shows those lines.

```
  message
    id, time, writer's name           as any message
    text      "Long BTC-PERP · https://trade.example/t/42
               New position"          what an older reader shows
    words     "New position"          what a newer reader shows
    cards     [ card, ... ]           up to 4
```

> **Why it's built this way.** Putting cards beside, not instead of, a readable fallback means a space never splits into readers who can and cannot follow it. The cost is a few duplicated bytes per message.

### Opening the thing in your app

How a click is handled depends on where the card is drawn.

| Where | A click on the card | A click on a button |
|---|---|---|
| Web component, nothing intercepting | Opens the card's link in a new tab | Opens the button's link, if it has one |
| Web component, page calls `preventDefault()` on `uplink-embed` | Nothing opens; the page acts, from the card's kind and data | The same, with the button (and its id) in the event |
| The Uplink app | Hands the link to the system | Hands the button's link to the system. A button with only an id is not drawn |

On the web, a page embedding the chat inside its own app cancels the event and opens the trade in place:

```
chat.addEventListener('uplink-embed', (e) => {
  const { embed, action } = e.detail;      // action: the button, or null
  if (embed.kind === 'trade') {
    e.preventDefault();                    // keep the link shut
    openTrade(embed.data.trade, action?.id);
  }
});
```

A page can also draw cards its own way: a render hook is called for each card and returns something to show in its place, or nothing to leave the card to the chat.

In the Uplink app, the card is drawn under the message's words in a circle's channel, in a space's bubbles and in a chat drawn in an era's look, with the accent down its leading edge and the link's host above the title. A press hands the `https://` link to the operating system, which opens whichever app claims it: a universal link on iPhone and Mac, an App Link on Android. So the way to make a card open your app from inside Uplink is to give it a link your app claims; where your app is not installed, the same link opens your site.

> **Tip.** Use both kinds of button. An id is for your own page, where the web component hands it to you; a link is what works everywhere else, including the Uplink app. A button with both does the right thing in each place.

> **Note.** In the app, a message carries cards only alongside plain words: never with files, a sticker or a poll. The app's reading of cards is held to the SDK's own test vectors, copied into the app's tests.

### Sending one from the command line

The command line takes a card as JSON with the long field names, up to four times, and writes cards back the same way when it tails a chat:

```
uplink send "New position" \
  --embed '{"kind":"trade","title":"Long BTC-PERP","data":{"trade":42}}'
```

## Uplink Admin

Uplink Admin is an app for looking after circles and spaces, spaces made with the SDK among them. It runs on a Mac, on Windows and on Linux, and in a browser at satellite.im/app/admin. It took the place of the SDK's hosted dashboard: satellite.im/sdk/admin now leads there.[^1] It is built from Uplink's own code and shows Uplink's own screens, so a change made in it is the same signed change made in the app.

It signs in with your Uplink account, as a second computer does: by a code your phone scans, by username and password, or by recovery words. It never makes an account. It keeps a folder of its own, apart from Uplink's on the same computer, and starts only what looking after circles needs, so no friends' messages come to it.

### What it does for an SDK space

1. **Make a space.** It generates a new owner key and a space that key owns, and shows both: the link for your pages and the key to keep.
2. **Add a space by its link** and its owner's key. It checks that the key is the one the link names.
3. **People & roles**: who is in it, the roles and who holds each, and bans.
4. **Posting**: who may post, and the lines that put the chat on a page, with the layout and theme chosen. The choice is one of three, each a signed roster change:

| Choice | Roster change |
|---|---|
| Everyone | Newcomers are Members |
| Comments only | A Commenter role (invite, comment) becomes the newcomer role: a feed |
| Only roles | A Viewer role (invite only) becomes the newcomer role; newcomers read along |

5. **Automod**: the level, each kind's own setting, the space's own words, and the list of held messages to let through or remove.
6. **Chat**: read and write under a name of your choosing ("Team" to begin with), and delete messages for everyone.

> **Not yet.** Uplink Admin reads and writes rosters in form 1, as the app does, so it cannot look after the roles of a space whose roster a library or the command line has already signed. Choose one before you begin: Uplink Admin for a space people will also use in the app, and the libraries follow it. The automod's rules and approvals are in one form everywhere. Nor does it sign its messages and deletions in a space's chat yet, so the web component marks its posts "unverified". It works from a space's link and owner's key, so it doesn't look after members-only spaces or a group's channels either; a program does that with the libraries.

### Where the key goes

The space's key stays on your computer: in a file in Uplink Admin's own folder that only you can read, or, in a browser, sealed in that browser's storage for the site. It signs in to the relay and signs rosters there, and is sent nowhere. "Forget on this computer" takes it off; the space and everything in it go on.

> **Careful.** Copy the owner's key somewhere safe, such as a password manager, before leaving the page that made it. Whoever holds it owns the space, and nobody can give it back.

> **Tip.** The automod's rules and approvals took their present form with Uplink 0.13.62 and Uplink Admin 0.1.1. Uplink Admin does not update itself yet, so download it again if yours is 0.1.0.

## In short

- The web component is the TypeScript library with a face: each visitor's browser holds its own key, signs, seals and opens every message, and checks the roster and the automod. Use the pinned script line.
- Its attributes are `space`, `name`, `hub`, `mode` (chat, feed, live), `theme` and `header`; its events are `uplink-ready`, `uplink-message`, `uplink-error` and `uplink-embed`.
- A card is up to 8 facts, 3 buttons, an `https://` link and 2,048 bytes of the app's data; a message holds up to 4, with a text fallback for older readers.
- On a page, cancel `uplink-embed` to open the thing in place; in the Uplink app, a card opens through a link your app claims.
- A tag on an unsigned message reads "unverified": who wrote it is then the relay's word.
- Uplink Admin makes and runs a space with its owner's key, kept on your computer, beside the circles and spaces of your own account.

[^1]: The SDK's repository still holds the dashboard as two static files to build and serve yourself. It is built on the TypeScript library, so it writes form 2 rosters for a new space, and it holds the key in the tab's memory alone.
