# Uplink's documentation

For people working on Uplink. The guide for people using it is on [the website](https://uplinkmessenger.com/docs/).

New here? Read [where the code is](development/repos.md), then [testing](development/testing.md).

## What the app does

Features as people use them, and how each is built.

| Page | What it covers |
| --- | --- |
| [Chat map summaries](app/chat-map-summaries.md) | Summaries beside a long chat |
| [Command palette](app/command-palette.md) | Search and commands with ⌘K |
| [Context menus](app/context-menus.md) | What a right-click offers |
| [Desktop](app/desktop.md) | The Mac, Windows and Linux apps |
| [Discord profile pilot](app/discord-profile-pilot.md) | Checking a Discord username on a computer |
| [Drop](app/drop.md) | Sending files nearby, and sharing where you are |
| [Effects](app/effects.md) | Animated messages |
| [Follow this topic](app/follow-this-topic.md) | Being told when a subject comes up again |
| [Friends](app/friends.md) | Adding friends and what they see |
| [GitHub previews](app/github-previews.md) | Cards for GitHub links |
| [Work apps](app/work-apps.md) | Notion, Sentry, Vercel, Expo, Linear and Figma in a chat |
| [Groups](app/groups.md) | Chats with several friends |
| [Loading states](app/loading-states.md) | What to draw while something loads |
| [Me](app/me.md) | Your profile, and friends joining |
| [The same on every device](app/same-on-every-device.md) | What follows you between devices, and what stays on each |
| [Whether each network still answers](app/connection-checks.md) | How Uplink checks the other apps' connections and gets them back |
| [Motion](app/motion.md) | How things move, and when they don't |
| [Open space](app/open-space.md) | Rooms you walk around in a call |
| [Other apps' DMs](app/other-apps-dms.md) | Telegram, Signal, WhatsApp and the other networks |
| [Sign-ins on every device](app/sign-ins-on-every-device.md) | How a sign-in to another network reaches your phone |
| [Vault](app/vault.md) | Uplink Vault and other built-in features |
| [Whispers](app/whispers.md) | Speaking to one person in a group call |

## The network

Routes, relays and how messages travel.

| Page | What it covers |
| --- | --- |
| [Open network](network/open-network.md) | The plan the network follows: direct links, relays that talk, hosting one. Start here |
| [Routes](network/routes.md) | What a route is, and which one a message takes |
| [Circle relays](network/circle-relays.md) | Relays a circle keeps for itself |
| [Self hosting](network/self-hosting.md) | Running your own relay |
| [Username directory](network/username-directory.md) | One set of usernames for every official relay |
| [LoRa](network/lora.md) | Messages over Meshtastic radio |

## Security

Keys, encryption and getting an account back.

| Page | What it covers |
| --- | --- |
| [Forward secrecy](security/forward-secrecy.md) | Keys that change, so an old one opens nothing new |
| [Post quantum](security/post-quantum.md) | ML-KEM-768 beside P-256 |
| [Device approval](security/device-approval.md) | A new device is let in by one you have |
| [Compromise recovery](security/compromise-recovery.md) | New keys after a device was copied |
| [Proofs](security/proofs.md) | Account keys, signed statements and vouches |

## Payments

The wallet, Stardust and what is paid on Monad (its testnet, so far).

| Page | What it covers |
| --- | --- |
| [Wallet](payments/wallet.md) | Sending coins from a chat |
| [Stardust token](payments/stardust-token.md) | Stardust on the chain |
| [Onchain usernames](payments/onchain-usernames.md) | Usernames anyone can check |
| [Paid circles](payments/paid-circles.md) | Circles you pay to join |
| [Tips and pay to DM](payments/tips-and-pay-to-dm.md) | Tips on messages, and a price for strangers to write to you |
| [Relay proofs](payments/relay-proofs.md) | How relays are watched and paid |
| [Circle storage pay](payments/circle-storage-pay.md) | Paying people who store a circle's files |

## Plugins

Making a plugin, and the Marketplace.

| Page | What it covers |
| --- | --- |
| [Plugin SDK](plugin-guides/plugin-sdk.md) | The plugin format and its tools. Start here |
| [Plugin effects](plugin-guides/plugin-effects.md) | Making a visual plugin |
| [Plugin workspaces](plugin-guides/plugin-workspaces.md) | Plugins in workspaces, their actions and connections |
| [Marketplace](plugin-guides/marketplace.md) | Submitting, reviewing and installing |
| [Plugin catalog](plugin-guides/plugin-catalog.md) | Every plugin that ships with the app. A test writes this page |

## Working on Uplink

Where code is, testing, CI and releasing.

| Page | What it covers |
| --- | --- |
| [Repositories](development/repos.md) | Which repository holds what, and how the parts fit. Start here |
| [Testing](development/testing.md) | What each kind of test covers and how to run it |
| [CI](development/ci.md) | What GitHub runs, and how a release is made |
| [How a screen is made](development/interface.md) | Ten rules for every screen, new or touched |
| [Quality](development/quality.md) | The code quality report |
| [App Store](development/app-store.md) | The iPhone and iPad build for the App Store |
| [Incremental updates](development/incremental-updates.md) | Downloading only what changed |
| [Performance profiler](development/performance-profiler.md) | Measuring a running build |
| [One Rust core](development/rust-core.md) | The Rust library under every screen: how it works, how to add to it, how far the move is |
| [The plan for one Rust core](development/rust-core-plan.md) | What moves out of Dart, in what order, and where it would be right to stop |
| [Taking a part of the move to Rust](development/rust-core-handoff.md) | What belongs in the core, who has which part, and how one is moved and handed back |

## Reports

Dated audits and measurements. Each says how things were on its day and is not kept up to date.

| Page | What it covers |
| --- | --- |
| [What should move to Rust](reports/rust-core-audit/README.md) | All of the code, read for one question, 25 December 2026 |
| [Performance audit](reports/performance-audit.md) | Performance, 20 November 2026 |
| [Performance audit 2](reports/performance-audit-2.md) | The running Mac app, 11 December 2026 |
| [Performance audit 3](reports/performance-audit-3.md) | Performance, 16 December 2026 |
| [Refactoring assessment](reports/refactoring-assessment.md) | What was worth restructuring |
| [iOS release 310](reports/ios-release-310.md) | The iPhone release 0.14.6 |
| [Findings](reports/audit/findings.md) | The December audit: what it found |
| [Verification](reports/audit/verification.md) | What was run to check the fixes |
| [Release qualification](reports/audit/release-qualification.md) | What a release had to pass |
| [Relay](reports/audit/relay.md) | The relay |
| [Relay implementation](reports/audit/relay-implementation.md) | What was changed in the relay |

`plugins/` holds the [plugin examples](https://github.com/UplinkMessenger/plugins), a repository of its own (`make examples`).

## Adding a page

Put it in the folder for its subject, name it in lower case with hyphens, and give it a row here. A page with a date in it that will not be kept up to date goes in `reports/`.
