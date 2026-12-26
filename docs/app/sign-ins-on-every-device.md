# Signing in to other networks on every device

How a sign-in to Slack, Discord and the others, made on one device, reaches the person's other devices, and what a phone does where it can't. How each network works is in [other apps' DMs](other-apps-dms.md); whether one still answers is in [connection checks](connection-checks.md).

## What happens on an Android phone

| Network | After signing in on the computer | With no computer |
| --- | --- | --- |
| Slack, Messenger, Instagram | Signed in by itself, with every Slack workspace | Copy the sign-in from a computer's browser |
| X | Made ready, then asks for the X Chat passcode, which is never shared | Copy the sign-in from a computer's browser, then the passcode |
| Telegram | Approved by the open computer | Phone number |
| Discord | Signs in for itself | Approve it in Discord's own app on the phone |
| WhatsApp | Signs in for itself | Phone number and an eight-letter code typed into WhatsApp |
| Signal | Signs in for itself | The code has to be on another screen: the person's open computer draws it, or a link shows it |

An iPhone runs none of these. The browser extension is for a computer's browser and is not suggested on a phone.

## How a sign-in travels

- The account keeps one sealed record on the relay. The relay can't read it. It holds the sign-ins (`entries`) and which plugins are on (`plugins`).
- A device that signs in writes its sign-in there. The relay tells the account's other devices, which read it at once. They also look every ten minutes and as the app comes to the front.
- A paired computer without the account's words asks its phone over their own link instead.
- Signing out on a device removes the sign-in from the record and leaves when that was. The other devices stay signed in and don't put it back.

## Which wins

- **The last thing the person did stands.** A network switched off stays off, until they sign in to it, or switch it on, on some device after that. A phone then switches it on again; a computer keeps its own switch.
- **Of two sign-ins, the newer one is kept.** A device that took a sign-in from another counts it as made when it was made, not when it arrived.
- **A sign-in signed out of on a device is not used there again.** A new one is.
- **One that fails is tried five times** over about a day, further apart each time.
- **What was on before the list of switches began** is no decision, and brings nothing back.

## Where the code is

| What | Where |
| --- | --- |
| The rules above, and reading, writing and joining the record | `native/core/src/sign_ins`, held to `native/core/vectors/sign_in_vectors.json` |
| The networks on this device, for the core | `lib/inbox/curl_sync.dart` |
| Which plugins are on | `native/core/src/sign_ins/switches.rs`, and this device's in `lib/plugins/plugin_sync.dart` |
| Telegram's approval by another device | `lib/inbox/telegram_approval.dart` |
| A code drawn on the person's own computer | `lib/inbox/code_on_computer.dart`, `lib/ui/inbox/phone_code_window.dart` |
| The sign-in screen | `lib/ui/inbox/inbox_signin_helper.dart` |
| Staying connected behind another app | `lib/app/keep_running.dart` |
