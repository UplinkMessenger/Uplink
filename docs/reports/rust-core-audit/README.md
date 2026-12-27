# What should move to Rust: the audit

On 25 December 2026 all of Uplink's code was read, area by area, with one question: what should leave Dart for one Rust core, and what would that give? These ten chapters are the answer. [The plan](../../development/rust-core-plan.md) says in what order it is done, and [One Rust core](../../development/rust-core.md) how the core works.

Each part was read once in full, then a second time by a reader who tried to prove the first one wrong. Times are from an idle Apple M5, compiled Dart against Rust. **No phone was timed, and only small pieces in a browser**, so the largest gains, on slow phones, are still to be shown.

**The chapters describe the code before anything moved.** Keys and seals have moved since, so `packages/uplink_crypto` is now [packages/crypto](../../../packages/crypto/), `native/core/src/keys.rs` is now [crypto](../../../native/core/src/crypto/), and part of chapter 1 is history. The chapters are not kept up to date.

## What was found

1. **One primitive took most of the time that Rust can save.** A signature, a check or a new key costs 1.1 to 2.8 ms in compiled Dart and 0.03 to 0.1 ms in Rust. Signing in, joining a circle and catching up are each a row of those. This is the part that has moved.
2. **The rest is mostly not slow because of Dart.** It writes a whole record for one message, works out a whole list for one change, or does a thing twice. Several of those have a cure in Dart, named in each chapter.
3. **Handing work to a Dart worker can cost as much as doing it.** A large record is copied on the thread that draws. Data has to live where it is worked on, which is the best argument for a core that keeps the data.
4. **The same rule is written up to fifteen times.** Automod exists six times, the client of the helper programs four times, the notification rules in Dart and in Kotlin. Where no shared examples hold copies together, they differ.
5. **The core could not speak first, keep time or ask for anything.** Every large unit in every chapter waits for that.

## In numbers

| Chapter | Dart read, in lines | Could leave Dart |
| --- | ---: | ---: |
| 1. [Keys, encryption and the account](01-keys.md) | 19,180 | 16,450 |
| 2. [The network](02-network.md) | 33,870 | 30,977 |
| 3. [Spaces, circles and the relay](03-spaces.md) | 65,674, of which 43,481 are the relay | 18,647 |
| 4. [What a device keeps](04-store.md) | 29,943, of which 18,600 are Kotlin | 10,740 |
| 5. [Other apps' chats](05-networks.md) | 20,392 | 16,777 |
| 6. [What the screens work out](06-screens.md) | 193,416 | 25,648 |
| 7. [Calls, sound, pictures and files](07-calls-files.md) | 26,558 | 16,961 |
| 8. [The assistant, summaries, plugins, money](08-features.md) | 68,992 | about 42,000 |
| 9. [The systems it runs on, building and testing](09-platforms.md) | 34,958, of which 19,000 are Swift, C++ and Kotlin | 7,362 |
| 10. [Across all of it](10-across.md) | counted above | 1,031 |

The last column adds to about 186,600, and to **about 157,000 lines of Dart** once other languages and what two chapters both count are taken out. Not one of these figures takes off the Dart that comes back to ask the core and to hold what a screen reads. The relay stays in Dart.

## Can go today

Each chapter ends with code that nothing calls, or that is there twice, with the search that shows it. Without what waits for an answer below, it comes to about 7,000 lines, and none of it needs Rust.

## Smaller questions

The plan asks the five that decide its course. These are smaller, and nothing waits on them but their own part.

### Finish it, or take it out?

| | Lines | Chapter |
| --- | ---: | --- |
| **Dial-Up.** The look is retired, but a person's own CSS can still bring it back, and 93 files ask about it | 1,250 | [6](06-screens.md), [8](08-features.md) |
| **Resource packs.** Off since the looks changed, with the same back door | 706 | [8](08-features.md) |
| **Nameplate art that only tests draw** | at least 3,690 | [6](06-screens.md) |
| **Bluesky and Mastodon.** Written and never started | 1,349 with tests | [5](05-networks.md) |
| **Teams and Google Chat.** No helper program is published | 2,560 | [5](05-networks.md) |
| **LinkedIn's helper.** Ships in no build, but CI still builds it | 2,877 of Go | [5](05-networks.md) |
| **Discord's proof of a name in a browser.** Needs a client id that no release gives | 395 | [5](05-networks.md) |
| **Linking a network by a code in one's profile.** Cannot be reached | 120 | [1](01-keys.md) |
| **Callsign marks** on banners and QR codes. Off | | [1](01-keys.md) |
| **Groups of spaces.** Kept and synced, with no way to them | 155 of screens | [6](06-screens.md) |
| **The workspace's Activity page.** No way in | 90 | [6](06-screens.md) |
| **The live chat card for many circles at once** | 130 | [6](06-screens.md) |
| **The Mac's VPN for the whole computer.** Built, and off until Apple's signing for it is set up | 708 | [2](02-network.md) |
| **Stardust's move from version 1**, in the app and the relay. Does anyone still need it? | 718 | [3](03-spaces.md), [6](06-screens.md) |
| **Half a stage of public relays** that nothing starts | 290 | [3](03-spaces.md) |
| **`claude_fix.dart`**, which works on Uplink's own source. A plugin, a tool, or nothing? | 858 | [3](03-spaces.md) |
| **The review tool** inside every shipped build | 200 | [9](09-platforms.md) |
| **Telegram's earlier words of an edited message.** Never written, since the app gives no folder | 24 | [5](05-networks.md) |

### Which way should it work?

- **Hosting a relay from an Android phone:** as a program of its own, as the adapters are, inside the app as now, or not at all? ([2](02-network.md))
- **How a host's disk is divided among circles:** offers and the store use different rules today. ([2](02-network.md))
- **Groups by username:** only on Android phones, or everywhere once they are in the core? ([2](02-network.md))
- **Search:** everything a phone holds, or keep the rule that a broad search finds old texts by their last line only? ([6](06-screens.md))
- **Where a run of messages breaks:** there are five rules, from 3 to 10 minutes. ([6](06-screens.md))
- **Sizes of files:** by 1,000 or by 1,024? Five functions do each. ([6](06-screens.md), [10](10-across.md))
- **A call packet for one person:** to that person alone, as whispers go, or to the whole room as now? ([7](07-calls-files.md))
- **The Files log:** a checkpoint now, so a long list need not be read from its start, or later? ([7](07-calls-files.md))
- **Files that folder sync brings down** are kept in the folder and in the app's cache. Only in the folder? ([7](07-calls-files.md))
- **A chat's attachments:** a lane of their own now, or with the new transfer engine? ([7](07-calls-files.md))
- **The week's TL;DR** counts muted and snoozed chats, and the day's does not. ([8](08-features.md))
- **Kinds** judges spam by the standard settings, and a phone's notifications by the person's own. ([8](08-features.md))
- **The plugin SDK's `circleMenu` slot** was offered and is never drawn. Draw it, or take it out? ([8](08-features.md))
- **Updates:** a computer looks every hour, an Android phone every twelve. One rule? ([9](09-platforms.md))
