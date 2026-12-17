# What comes next (Coming soon)

> Planned SDK and relay work, including media, search, calls and direct messages.

The [TypeScript SDK is available on npm](https://uplinkmessenger.com/docs/sdk/install/). The [web widget](https://uplinkmessenger.com/docs/sdk/web/) ships as a pinned script. The source checkout also includes [groups, channels and group profiles](https://github.com/UplinkMessenger/uplink-sdk#readme). Check package and relay support separately.

The [SDK source build](https://uplinkmessenger.com/docs/sdk/install/#source) supports spaces, chat and moderation, in code, [on a web page](https://uplinkmessenger.com/docs/sdk/web/) and from [the dashboard](https://uplinkmessenger.com/docs/sdk/dashboard/), with threads three levels deep, reactions, [pinned messages](https://uplinkmessenger.com/docs/sdk/chat/#pins), [comments turned off on a post](https://uplinkmessenger.com/docs/sdk/chat/#comments), [members-only spaces](https://uplinkmessenger.com/docs/sdk/members-only/), and the device's side of [push notifications](https://uplinkmessenger.com/docs/sdk/push/). These are what is planned next, roughly in order. Each gets its own page when it is out. Several need work on Uplink's relay as well as in the libraries, so they come when the relay has it too.

| What | What it'll do |
| --- | --- |
| **The relay's side of pushes and members-only spaces** (Coming soon) | Uplink's relay sending pushes to APNs and Firebase, and letting only a members-only space's members into its room, as `PROTOCOL.md` specifies. The libraries already do their side. |
| **The app reading them** (Coming soon) | Uplink's app showing replies under comments, reactions and pinned messages, keeping comments off where a post's are, and opening members-only spaces. Until then it shows replies as comments on their post. |
| **Join requests** (Coming soon) | Asking to join a group, and its leaders letting the asker in or turning them down, with a push to the asker. Needs the relay. |
| **Member and online counts** (Coming soon) | How many are in a space, and how many are there now. Needs the relay. |
| **Channel summaries and read markers** (Coming soon) | Each channel's last message and how many are unread, for a list of channels, and where someone has read to, kept the same across their devices. Needs the relay. |
| **Media and link previews** (Coming soon) | Pictures and video in a message, and a card for a link in one, sealed as the words are. Needs the relay. |
| **Mentions and tickers** (Coming soon) | `@mentions` that name someone in a message, and `$TICKER` tags that name a market, for an app to draw and act on. |
| **Reporting messages** (Coming soon) | Reporting a message to a space's moderators, into a queue where they see what was reported and act on it. |
| **Message permalinks** (Coming soon) | A link to one message, that opens its space at it. |
| **Public profiles and follows** (Coming soon) | A profile anyone can see, and following someone to see what they post. Needs the relay. |
| **History search** (Coming soon) | Searching what a space has said, beyond the messages a device holds. Needs the relay. |
| **A circle's spaces as one** (Coming soon) | Open a circle from its invite and reach every space in it through one object, instead of a link for each, so a platform can bring a whole circle into its own pages. |
| **UI kits** (Coming soon) | Ready-made chat screens for Flutter, React Native, and iOS, Android and desktop apps, that look and behave like Uplink's own. |
| **Calls, files and direct messages** (Coming soon) | Joining a voice space's call, sending and fetching files, and writing to one person, as the app does. |

Want something not on the list, or one sooner? Open an issue at [github.com/UplinkMessenger/uplink-sdk](https://github.com/UplinkMessenger/uplink-sdk/issues), or [share feedback](https://uplinkmessenger.com/docs/feedback/).

---

This page on the web: https://uplinkmessenger.com/docs/sdk/roadmap/
