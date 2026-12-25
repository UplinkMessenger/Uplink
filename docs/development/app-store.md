# The App Store build (iPhone and iPad)

> See [the 0.14.6 build 310 release checklist](../reports/ios-release-310.md) for the current store configuration, tests and remaining review work.

Matt, 2026-12-03: "strip back Uplink to build an iOS and iPad version of the app that will get approved by apple ...
the same app but maybe with a build flag to disable features, the goal is to get our core features working and not
worry as much about the specific connections to apps which skirt the line of ToS".

It is the same app built with `--dart-define=GHOST_STORE=appstore` (lib/store_build.dart). Every other build (Android,
the computers, the browser, an iPhone built without the flag) is unchanged.

```
tool/build/build-ios-store.sh            # the .ipa for App Store Connect, in build/ios/ipa
tool/build/build-ios-store.sh sim        # the Simulator, against Uplink's relay
tool/build/build-ios-store.sh sim-local  # the Simulator, against a relay on this Mac (port 8787)
```

The flag is a constant, so a release build leaves out everything it gates. App Review reads a feature that is there
but switched off as a hidden one (2.3.1), so nothing left out can be turned back on by any switch, developer mode
included. Tests draw the app as the store build with `StoreBuild.testAs(true)` (test/plugins/store_build_test.dart).

## What it keeps

Everything Uplink is for: friends by username, messages and groups sealed end to end, circles and their spaces
(chat, files, polls, voice), voice and video calls, screen sharing, recording a call and Scribe, live captions,
translation, the soundboard, watch together, game activity, the account (username, recovery words, password, devices),
the looks and fonts, folder sync, report, block, and Share feedback. Avatar frames and nameplates already bought stay
worn, and other people's are drawn.

## What it leaves out, and why

Each with the guideline it would fail. The Settings sections and built-in plugins are listed, with these reasons, in
`StoreBuild.sectionsLeftOut` and `StoreBuild.pluginsLeftOut`.

| Left out | Where | Why |
| --- | --- | --- |
| Automatic Alpha Testers invitation | First launch and the banner above conversations | The public release skips tester recruitment and its relay lookup, including after account restore (2.2). Ordinary circle invitations still work. |
| Other networks: Telegram, Signal, WhatsApp, Matrix, Google Messages, Discord (the inbox, Settings › Connections, their plugins, Discord servers in the rail) | lib/inbox/inbox.dart, lib/voice/discord.dart, lib/ui/shell/shell.dart | They sign in to other companies' services as the person, through unofficial clients and helpers, which their terms forbid (5.2.2, 5.2.3); Signal and WhatsApp through a helper on another device. |
| Texts, the default SMS app, encrypted texts, Ghost Keyboard | Settings: texts, android, encryption, keyboard | Android's own; an iPhone gives apps no texts, and naming another phone platform is turned down (2.3.10). |
| Stardust: the shop, the balance chip, Send stardust, the Stardust peek on a profile, levelling up a piece, "More in the shop", the bug bounty wording, the 0x address after sign-up | lib/ui/shop/shop_page.dart, conversations.dart, thread.dart, profile_bubble.dart, cosmetics_picker.dart, feedback_screen.dart, account_screens.dart | A currency bought and spent outside In-App Purchase for digital goods (3.1.1), earned for actions (3.2.2), and tied to crypto (3.1.5). It can come back as In-App Purchase later. |
| Wallet (ETH and USDC) | plugin `wallet` | Crypto wallets only from an organisation's account, and crypto in chats is looked at hard (3.1.5). |
| Claude in a circle, Notion | plugins `claude`, `notion`, lib/circles/claude.dart | Members' messages go to an outside AI without each member agreeing first (5.1.2(i)); Notion's token is shared with every member. |
| Voice changer | plugin `voicechanger` | Recordings go to ElevenLabs, an outside AI (5.1.2(i)). |
| Spotify DJ | plugin `spotify` | Spotify's sound captured and played to a call, which Spotify's terms forbid (5.2.3). |
| Codes, Kinds, Spam, Strangers, Cleaner, Quiet hours | plugins `codes`, `kinds`, `spam`, `strangers`, `cleaner`, `quiet` | They work on texts, which this build has none of: listed, they would be features that do nothing (2.1, 4.2). The Marketplace features Translate, Watch together and Record call instead. |
| Discord cloner | plugin `discordcloner` | Reads a Discord server through the person's own account, which Discord doesn't allow other apps on; this build has no Discord to read it from. |
| Human check | plugin `humancheck` | Sent from the person's account on another network, which this build has none of. |
| Updates | Settings › Updates, What's new, the update card over the conversations, the look for a newer version as the app opens and as each page does, every update call (lib/sms.dart, lib/main.dart, lib/ui/chat/conversations.dart) | The app downloading and installing itself; the App Store updates an App Store app (2.5.2, 2.4.5). |
| Developer mode, the app's API, Admin | Settings: developer, api, admin; lib/app_state.dart, lib/api | A hidden switch (2.3.1) that turns on scripts driving the app (2.5.2) and handing out Stardust. |
| Local agent gateway | Settings › Agents, lib/api/server.dart | This build disables the local HTTP server used by delegated agents. |
| Resource packs | lib/packs/resource_pack.dart | Drawn from a game's own pictures: someone else's work (5.2.1). The looks are drawn in plain stone. |
| curl sync | lib/inbox/curl_sync.dart | Fetches and shares other apps' sign-ins. |
| The Alpha pack's gift sheet ("Thanks for testing Uplink early") | lib/ui/look/pack_gift.dart | Reads as a test version (2.2). The pack is worn all the same. |
| Linked accounts that are "Coming soon", or that the relay can't sign in to yet; the Address (0x…) row; the texts' Encryption key | lib/ui/people/me.dart, lib/ui/account/account_screens.dart | Placeholders and features that don't work (2.1); an 0x address reads as a crypto wallet's (3.1.5). |
| The iPhone as a computer paired with an Android phone | lib/main.dart | Needs an Android phone (2.3.10); the iPhone is always a device of its own. |
| Signing in by scanning a code with a phone (the sign-in screen's Phone tab) | lib/ui/account/account_screens.dart | Only Uplink on an Android phone scans the code (2.3.10), and the screen said so. Username and password, or the recovery words, sign in. |

## What it adds

- **Delete your account**, in Settings › Profile & account › Account on an iPhone or iPad (5.1.1(v)): `Account.deleteAccount` gives up
  the username, deletes the account and both its blobs from the relay (`acct-delete`, signed by the account's key),
  and wipes the device. It is on every iPhone and iPad build, not only the store's.
- **Terms of use**, agreed to on the sign-up page ("By continuing you agree to ..."), with links to
  [terms](https://uplinkmessenger.com/docs/terms/) and [privacy](https://uplinkmessenger.com/docs/privacy/) (1.2). The page is website/docs/pages/terms.html.
- **Block** in one step, not only after a report (1.2): on an Uplink person's card (with Unblock), in the settings of
  the conversation with a friend (and Unblock there once blocked), on a friend's menu in Contacts (held), and undone in
  Settings › Blocked. On every build.
- **The conversation settings on a device of its own** no longer speak of a phone or texts: no "Number copied", no
  "on this computer", no Encryption row about the phone's keys (a friend's messages are always sealed), and no "as a
  text only where it can't". Every iPhone and computer that isn't paired with a phone.
- **Settings › Me** has no Number row or encrypted texts' key, and "Remove everything about me" speaks of this device
  and no number. Settings › Appearance's Bubbles no longer calls Uplink's colour Ghost Keyboard's anywhere but on the
  Android phone.
- **Photos on an iPhone or iPad**: a circle's + offers Photos beside Poll, and a friend's + offers Photos (Photos'
  own picker, no library permission); each goes under its own name, never the copy's. A friend's own picture is their
  face in conversations, in a circle when they are away, and in a call's bar, list and person sheet.
- **Settings › About** on the iPhone in this build, with Privacy policy and Terms of use (5.1.1(i)), and no "What's
  new" or version tapping.
- **ios/Runner/PrivacyInfo.xcprivacy**, the privacy manifest, in the Runner target's Resources.
- The camera and local network permission strings no longer speak of pairing an Android phone.
- VoiceFx's DeepFilter (noise suppression) is linked on the Mac only: its xcframework has no iOS slice, which kept the
  iPhone from building at all.

## App Store Connect

Uplink Messenger uses bundle ID `com.infamousvague.ghostmessaging` and Apple ID 6842636103. The name under the icon is Uplink.
Keep reviewer credentials and contact information in the private App Review fields. The [release record](../reports/ios-release-310.md) covers device testing, privacy, availability and compliance.

## English listing for 0.14.6

### Subtitle

Private chats, calls & circles

### Promotional text

Make plans in a private chat, settle a time with a poll, then meet in a voice room. Start with a username. No phone number required.

### Description

Uplink is a private messenger for friends and groups. Pick a username to get started. You don’t need a phone number or access to your address book.

MESSAGES AND PHOTOS
Send end-to-end encrypted messages and photos to friends. Start a group chat or invite people to a circle with a link.

CIRCLES
Keep a chat for the weekend plans, a space for shared files and a voice room where people can drop in. Run a poll when you need everyone to weigh in.

VOICE AND VIDEO
Call a friend or join a group call. Turn on live captions on supported devices. If you record a call, each person can choose whether to include their voice. Each included voice gets its own audio track.

YOUR PROFILE
Choose a display name, set a status and pick a look and font for your conversations.

PRIVACY AND SAFETY
Press and hold a message to report it, or open a person’s profile to report or block them. Circle owners can set moderation rules. You can delete your account from Settings.

### Keywords

messenger,encrypted,private,chat,voice,video,calls,groups,circles,photos,polls,friends

### Support

https://uplinkmessenger.com/docs/feedback/

### Marketing

https://uplinkmessenger.com/

### Privacy policy

https://uplinkmessenger.com/docs/privacy/
