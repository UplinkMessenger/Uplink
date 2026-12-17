# Telegram, Signal and more

> Your other chats in one inbox: linking Telegram, Signal, WhatsApp, Discord and the rest, and which work on which device.

Link your other chat accounts and their conversations show in Messages beside your texts: read, reply, react, all in one place. Each has its page in **Settings › Connections**. Your messages go between your device and that network directly, never through Uplink's server.

## Connect a network

Choose a service under **Settings › Connections** or in Plugins. Press **Connect**, then sign in. Both pages control the same connection. **Disconnect** signs you out and stops the adapter.

None of them is an official Uplink connection: each signs in the way that network's own website or app does. Some don't allow other apps at all, and those show a warning you agree to first.

On a computer, Uplink downloads the selected adapter and checks it before use. If it fails, try the download again. On supported Android builds, choose **Install**, finish installing the matching adapter in Android, then return and choose **Check installation**. Android manages the separate package. You can uninstall it from system settings.

Your texts, with Google Messages and its RCS chats, are separate: see [Texts and conversations](https://uplinkmessenger.com/docs/texts/).

## Which networks work where

Teams and Google Chat require a build with their respective sign-in configuration and an available adapter. A service marked unavailable cannot be connected on that device.

| Network | Android | Mac (Apple silicon) | Windows, Linux |
| --- | --- | --- | --- |
| Telegram, Signal, WhatsApp, Matrix | Yes | Yes | Not yet |
| Messenger, Instagram, Discord, X, Slack | Yes | Yes | Yes |

A Mac with an Intel processor has none of these yet. Neither does Uplink in a browser: a web page can't run the part that connects them. Where a network doesn't work, its page says **Not in this build**.

## Telegram

1. **Your phone number**

   Open **Settings › Connections › Telegram**, turn on **Connect Telegram** and tap **Sign in**. Then type the number of your Telegram account, with its country code.
2. **The code**

   Telegram sends a code to your Telegram app (or texts it). Type it in.
3. **Your two-step password, if you have one**

   If your Telegram account has a cloud password, Uplink asks for it. Then your chats arrive.

On a Mac linked to your Android phone, where Uplink is signed in to Telegram, **Approve on my phone** signs you in with no number and no code.

## Signal

1. **Link Signal**

   Open **Settings › Connections › Signal**, turn on **Connect Signal** and tap **Sign in**. A QR code shows.
2. **Scan it with Signal**

   On the phone where Signal is set up: Signal's **Settings › Linked devices › Link new device**, then scan the code. Uplink becomes one of your linked devices, like Signal's desktop app.

   If Signal is on the phone you're linking from, it can't scan its own screen: **Show it on another screen** gives you a link that opens the code on a computer or tablet.

Messages from before you linked don't come over; everything from then on does.

## WhatsApp

> **WhatsApp doesn't support this.** WhatsApp has no official way for other apps to link, and it may ban accounts it sees using unofficial apps. Uplink tells you this before linking. Only link an account you could live without.

1. **Read the warning**

   Open **Settings › Connections › WhatsApp**, turn on **Connect WhatsApp** and tap **Sign in**. It shows the warning; tap **I understand, link WhatsApp** to go on.
2. **Scan or type the code**

   Scan the QR code with WhatsApp's **Linked devices › Link a device**, or tap **Link with phone number instead** and type the 8-letter code into WhatsApp. Your recent chats come over.

## Matrix

Any Matrix server works. Open **Settings › Connections › Matrix**, turn on **Connect Matrix** and tap **Sign in**. Type your server or whole user id (like `@you:matrix.org`; empty means matrix.org), and sign in in the browser. Servers that still take a password have **Or with a password**. To read older encrypted messages, use **Unlock older messages** with your recovery key.

## Messenger, Instagram, Discord, X and Slack

These sign in with your browser's own sign-in. The [browser extension](https://uplinkmessenger.com/docs/browser-extension/) does it for every device, or you can paste a request copied from the site's developer tools. **Messenger** and **Instagram** bring your chats. **Discord** brings your direct messages and group chats, and each server you choose as a workspace on the rail, with no voice: see [Discord](https://uplinkmessenger.com/docs/discord/). **X** brings your direct messages; they're end-to-end encrypted, so Uplink asks once for your 4-digit X Chat passcode (the one x.com/messages asks for) and doesn't keep it. **Slack** puts each workspace on the rail, below your circles, with its channels and direct messages; add another from a workspace's menu.

None of them allows other apps, so you agree to a warning first. Discord's terms forbid automating a user account and Discord can disable an account that does; X may lock or limit an account; a Slack workspace's admins may sign the session out.

## Coming soon

| Network | Status |
| --- | --- |
| Microsoft Teams | (Coming soon) Built, for work or school accounts. Signing in isn't set up in the app yet. |
| Google Chat | (Coming soon) Built, for Google Workspace accounts. Signing in isn't set up in the app yet. |
| Bluesky | (Coming soon) Built; sign-in uses an app password with direct messages allowed. |
| Mastodon | (Coming soon) Built. |

## Threads

A thread in Slack or Matrix stays a thread in Uplink: its replies are kept off the main chat, under an **N replies** line on the message they answer. Press it to read the thread (beside the chat on a computer, as its own page on a phone). **Reply in thread** sends into the network's own thread, so people there see it where they expect it. A reply in a Slack thread doesn't move its channel to the top of Messages.

## On every device

Messenger, Instagram, Discord, X and Slack need signing in only once: the [browser extension](https://uplinkmessenger.com/docs/browser-extension/)'s sign-in, or one device's, reaches your other devices. X still asks each device for your passcode. Telegram, Signal, WhatsApp and Matrix are signed in to on each device. A device that was off, or whose first try failed, tries again after 5 minutes, 30 minutes, 3 hours and 20 hours. A network you switched off on purpose stays off, and one you signed out of isn't signed in again behind your back.

## Messages from strangers

The [Human check](https://uplinkmessenger.com/docs/human-check/) plugin can hold a first message from someone new on the networks you choose until they answer a question, out of Messages and without a notification.

## Unlinking

Open the network in **Settings › Connections** and sign out or unlink. Its chats leave Uplink, with the names, numbers, pictures and files it brought to that device. If you're offline, the sign-out is finished when you're back. Nothing is deleted from the network itself.

---

This page on the web: https://uplinkmessenger.com/docs/networks/
