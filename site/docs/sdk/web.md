# Add live chat to your website

> Add a chat room, livestream chat or a feed with comments using two lines of HTML. Visitors choose a name. Anyone with the link can read the room.

Uplink’s open-source chat widget works on a static HTML page, in [React](https://uplinkmessenger.com/docs/sdk/web/#react) or in [Next.js](https://uplinkmessenger.com/docs/sdk/web/#next). Use Uplink’s relays or [run your own](https://uplinkmessenger.com/docs/self-hosting/). No npm package or backend is required for the HTML embed.

## Embed a live chat room

[Create a room in Uplink Admin](https://satellite.im/app/admin/), called a **space** in Uplink. Save the owner key privately. Copy only the space link and replace `YOUR_SPACE_LINK` below. [Room setup and permissions](https://uplinkmessenger.com/docs/sdk/dashboard/)

**Anyone with the link can read the room.** Messages are encrypted between participants, including people who open the page. Keep billing questions and private support conversations out of public rooms.

```html
<script src="https://satellite.im/sdk/uplink-chat-0.1.0-6ea9920f0f6c.js" integrity="sha384-Lv5C9dlB/m/qzWzAL5mV7DNvC/l9AbtV5fP68h1nVUih5QyTKKk7VKEUGgiD8aCz" crossorigin="anonymous" defer></script>
<uplink-chat space="YOUR_SPACE_LINK" mode="chat" theme="auto"></uplink-chat>
```

Paste both lines inside the page body. The script loads a fixed version of the widget. To update it, replace the script URL and its integrity hash together. The widget fills the available width and defaults to 480 pixels tall.

In the [interactive example](https://uplinkmessenger.com/docs/sdk/web/#widget-builder) with JavaScript enabled, leave the link blank and choose **Try a demo room**. This creates a separate test room on Uplink’s network for this page visit. Use sample messages only. For your own room, paste its public link and choose **Preview room**.

## Test the connection

Serve your page over HTTPS or localhost. Open it in two browser profiles, choose different display names and send a message from each. Both visitors should see both messages. People with the same link can join from Uplink too.

- **No widget?** Check the browser console for a blocked script or a mismatched integrity hash. Copy the whole script tag again.
- **Can’t connect?** Check that the link includes everything after `#`. Your page must allow the HTTPS script and a WebSocket to the chosen relay. The default hub is `wss://satellite.im/hub`. For a [local relay](https://uplinkmessenger.com/docs/sdk/install/#relay), match its configured host and port.
- **Can read but can’t write?** Check [who can write](https://uplinkmessenger.com/docs/sdk/dashboard/#write) in Admin. A layout change alone does not change permissions.

The widget uses custom elements, WebSockets and browser storage. The [example tests](https://github.com/UplinkMessenger/uplink-sdk/tree/main/examples/website-chat) run in Chrome. Check the browsers you support before launch. The SDK is under active development.

For a busy room, plan for [history and moderator roles](https://uplinkmessenger.com/docs/sdk/global-chat/). The [chat library](https://uplinkmessenger.com/docs/sdk/chat/) receives up to 300 recent packets from the relay, up to a month old. Check hosting terms and capacity with the relay operator before a large event.

## Add chat beside a livestream

Assign a [moderator](https://uplinkmessenger.com/docs/sdk/moderation/) in Admin before the event. Check that viewers can post and that the moderator can remove a test message.

Put the script tag from the embed above on your page once. The following layout places a room beside your video and stacks the two on narrow screens. Replace the video URL and space link. Live mode shows one compact line per message.

```html
<style>
  .event { display: grid; gap: 1rem; grid-template-columns: 2fr 1fr; }
  .event video, .event uplink-chat { width: 100%; min-width: 0; }
  @media (max-width: 760px) { .event { grid-template-columns: 1fr; } }
</style>
<div class="event">
  <video controls playsinline src="YOUR_VIDEO_URL"></video>
  <uplink-chat space="YOUR_SPACE_LINK" mode="live"></uplink-chat>
</div>
```

## React 19

In a client-rendered React app, place the script tag from the HTML embed once in `index.html`. Render the custom element from a JSX component and pass the space link as a string.

```jsx
export default function CommunityChat({ space }) {
  return <uplink-chat space={space} mode="chat" theme="auto" />;
}
```

## Next.js App Router

Use this client component in a page. Next.js loads the script after hydration. Pass the same public link as the `space` prop.

```jsx
'use client';
import Script from 'next/script';

export default function StreamChat({ space }) {
  return (
    <>
      <Script src="https://satellite.im/sdk/uplink-chat-0.1.0-6ea9920f0f6c.js" integrity="sha384-Lv5C9dlB/m/qzWzAL5mV7DNvC/l9AbtV5fP68h1nVUih5QyTKKk7VKEUGgiD8aCz" crossOrigin="anonymous"></Script>
      <uplink-chat space={space} mode="live" theme="auto" />
    </>
  );
}
```

For complete projects, see the [HTML, React and Next.js examples](https://github.com/UplinkMessenger/uplink-sdk/tree/main/examples/website-chat). To build your own interface or run a bot, [install the TypeScript SDK](https://uplinkmessenger.com/docs/sdk/install/) instead.

## Visitors

The first time someone opens the page, their browser makes them a key and keeps it in your site's storage, so they come back as the same person. They pick a name before they first write, and can change it from the chat. Each site's visitors have their own key: the same person on two sites is two people.

The browser also keeps who runs the chat, as the owner or an admin last signed it, so somebody since removed can't pass themselves off as an admin to a visitor who comes back. A first visit, or one after the site's storage was cleared, has nothing to hold it against: until the visitor hears the owner's latest word, somebody who was an admin once can look like one still and, in that visitor's browser, hide messages or shut them out. They can't write as the owner.

The owner and the moderators can take a visitor's message away from the Uplink app or Uplink Admin too. Those don't sign a deletion yet, so the chat takes the relay's word for who sent it: a dishonest relay could use that to hide visitors' messages from the people reading through it, also ones already on the screen. It can't change what anyone wrote, write in their name, or hide what the owner, the admins and the moderators signed. In a feed, a leader's signed posts are out of its reach too where their role may manage messages or is of rank 20 or more.

The link is in the page, so anyone who can read the page can read the chat. That is what a site's chat is for. For anything private, use a space whose link you don't publish.

A space where [only people given a role may write](https://uplinkmessenger.com/docs/sdk/moderation/#newcomers) shows newcomers the chat and tells them they can read along. One where [newcomers may only comment](https://uplinkmessenger.com/docs/sdk/moderation/#feed) tells them to open a post's comments to join in.

## Attributes

| Attribute | What |
| --- | --- |
| `space` | The space's link. Required. |
| `name` | A name to write under, for a page that knows who its visitor is. Leaves out the step where they pick one. |
| `hub` | A relay's hub, `wss://…/hub`, where it isn't the one the link names or Uplink's own. |
| `mode` | `chat`, the default; `feed`: each message a post, with its comments a click away ([A feed](https://uplinkmessenger.com/docs/sdk/web/#feed)); or `live`: one line a message, as beside a stream. |
| `theme` | `auto`, the default, follows the visitor's system; `dark` or `light` keep to one. |
| `header` | `off` leaves out the bar with the space's name, who is here and Open in Uplink. |

Change `space`, `name`, `hub` or `mode` from script and the chat follows.

## From script

Place this script after the element in the page body, before the deferred widget script runs.

```html
<script>
const chat = document.querySelector('uplink-chat');
chat.addEventListener('uplink-ready', () => console.log('Connected'));
chat.addEventListener('uplink-message', () => console.log('New message'));
chat.addEventListener('uplink-error', (e) => console.warn(e.detail.error));
</script>
```

After the ready event, use `await chat.send('hello')` in a send button handler and `chat.reconnect()` to retry a connection.

| Event | When, and its detail |
| --- | --- |
| `uplink-ready` | The chat is open. `{ id, space }`: the visitor's id and the space's name. |
| `uplink-message` | A new message from someone else (`send` hands back the visitor's own). `{ message }`, a [Message](https://uplinkmessenger.com/docs/sdk/chat/#message). |
| `uplink-embed` | A card in a message, or one of its buttons, was clicked. `{ message, embed, index, action, link }`: the message, the card, which of its cards, the button (or `null`) and the link it would open. Cancelable: `preventDefault()` keeps the link shut ([Cards](https://uplinkmessenger.com/docs/sdk/web/#cards)). |
| `uplink-error` | The chat could not open, or the connection was lost. `{ error }`, words to show or log. |

`chat.chat` is the [SpaceChat](https://uplinkmessenger.com/docs/sdk/chat/) the element opened, once it is open, for a page that wants more than the element shows: the roster, threads, who is typing.

## Add comments to an announcement feed

In Uplink Admin choose **Leaders post, everyone comments**, then give each author the Member role. Test with a new visitor who can comment but cannot start a post. With `mode="feed"` each message is a post, in a card of its own, with its comments counted under it; a click opens them over the list, with a way back. Where the space's newcomers have [`comment`](https://uplinkmessenger.com/docs/sdk/moderation/#feed) and its leaders Member, leaders post and everyone else comments. In `chat` a message's thread opens the same way, from Reply in thread.

```html
<uplink-chat space="YOUR_SPACE_LINK" mode="feed"></uplink-chat>
```

Use the same script tag as the chat example. For a separate discussion room beside the feed, add another widget with its own space link.

## Cards

Messages with [cards](https://uplinkmessenger.com/docs/sdk/embeds/) show them under their words: title, facts, buttons and footer, with the card's colour down its edge. A click fires `uplink-embed`; where the page doesn't call `preventDefault()`, the card's or button's link opens in a new tab. An app with the chat inside it takes the click and opens the trade itself:

```
chat.addEventListener('uplink-embed', (e) => {
  if (e.detail.embed.kind !== 'trade') return;
  e.preventDefault();
  openTrade(e.detail.embed.data.trade, e.detail.action?.id);
});

// The visitor can send one too:
await chat.send('New position', { embeds: [{ kind: 'trade', title: 'Long BTC-PERP', data: { trade: 42 } }] });

// Your own drawing: a node in the card's place, or null to leave it to the chat. Clicks in it are yours.
chat.renderEmbed = (embed, message, index) => (embed.kind === 'trade' ? tradeCard(embed.data) : null);
```

## Your own accounts

By default, let the widget create a device-only visitor identity in each browser. No key needs to come from your server.

For a site-managed visitor who uses several devices, create a separate chat key per account exclusively for this site. The site can act as that visitor. Keep the key in a protected server store and release it only to that signed-in account. Scripts on the page can access it.

> **Visitor keys only.** Never supply a personal Uplink account key, owner key or administrator key to the widget.

```
chat.keys = UplinkChat.Keys.fromHex(siteVisitorKey);  // or the hex as it is
chat.setAttribute('name', account.displayName);
```

Whoever has a key writes as it, so send it only to the person it belongs to, over your own signed-in connection.

## Look

It has Uplink's own look, light or dark. Each colour, the corners and the font can be set on the element:

```
uplink-chat {
  --uplink-bg: #fff; --uplink-panel: #f5f5f2; --uplink-panel-2: #ecece8;
  --uplink-mist: rgba(5,5,7,.05);
  --uplink-ink: #050507; --uplink-ink-2: rgba(5,5,7,.74); --uplink-ink-3: rgba(5,5,7,.52);
  --uplink-line: rgba(5,5,7,.13); --uplink-line-2: rgba(5,5,7,.24);
  --uplink-accent: #050507; --uplink-on-accent: #fff; --uplink-danger: #c8372c;
  --uplink-radius: 10px; --uplink-radius-sm: 6px; --uplink-font: system-ui, sans-serif;
}
```

Role colours set in the space show on names, and owners, admins and moderators carry a tag beside theirs. On a message its writer didn't sign, as the Uplink app's aren't yet, the tag reads *Owner · unverified*: who wrote it is then the relay's word.

## With a bundler, or on your own server

The browser widget is distributed as a script. The npm library `@uplinkmessenger/uplink-sdk` provides the underlying API. To serve the widget yourself, build the [web project](https://github.com/UplinkMessenger/uplink-sdk/tree/main/web) in the SDK checkout.

```sh
cd js && npm ci
cd ../web && npm ci && npm run build
```

Serve the pinned file named in `web/dist/integrity.json` with its matching hash, or import `web/dist/uplink-chat.mjs` from your own client bundle.

---

This page on the web: https://uplinkmessenger.com/docs/sdk/web/
