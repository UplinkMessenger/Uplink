# The app

One Flutter package, `ghost_messaging`. It starts at [main.dart](main.dart) on phones and computers and at [web/main.dart](web/main.dart) in a browser. A folder holds what one feature knows and does. Its screens are in [ui](ui/), and controls that any screen uses are in [kit](kit/) and [ui/common](ui/common/).

A file ending in `_io`, `_web` or `_none` is one platform's half of the file with the same name without the ending. A file ending in `.g.dart` is written by a script in [tool](../tool/), so change the script instead.

## Loose files

What nearly every folder uses: `app_state.dart` (the person's choices), `sms.dart` (conversations and messages, from every network), `site.dart` (Uplink's addresses), `platform_info.dart` and `store_build.dart` (what this device and build can do), and `app_version.dart` and `changelog.dart`, which the release scripts read. Anything else goes in a folder.

## Talking

| Folder | What it holds |
| --- | --- |
| [chat](chat/) | One conversation: replies, mentions, edits, scheduled messages, reactions, effects, stickers |
| [circles](circles/) | Circles and their spaces, keys, relays and permissions |
| [friends](friends/) | Friend requests, who is on, safety numbers, vouches, groups and handover to a new device |
| [voice](voice/) | Calls and voice channels, recording, captions and the soundboard |
| [topics](topics/), [tldr](tldr/) | Topics and maps of a chat, and the summary dashboard |
| [emoji](emoji/), [mcp_images](mcp_images/) | Emoji search, and pictures made by a connected image service |
| [invites](invites/) | Invites kept sealed for someone who isn't on Uplink yet |
| [notes](notes/) | The one note shared by an account's devices |
| [automod](automod/), [safety](safety/) | Word rules for spaces, and reporting a person or message |

## Accounts and other apps

| Folder | What it holds |
| --- | --- |
| [account](account/), [me](me/) | The account, its recovery words, username, profile and linked identities |
| [app_lock](app_lock/), [vault](vault/) | The PIN or biometric lock, and the password vault |
| [inbox](inbox/) | Chats from other networks, one adapter each, and the helpers they run |
| [gm](gm/) | Google Messages sign-in, and telling a computer whether RCS is on |
| [discord_clone](discord_clone/) | A Discord server copied into a circle |
| [github](github/), [notion](notion/), [games](games/) | Link cards, Notion pages and what someone is playing |
| [claude](claude/), [ai](ai/), [agents](agents/) | The Claude chat, models that run on the device, and agents allowed to act |

## Network, files and money

| Folder | What it holds |
| --- | --- |
| [net](net/) | The routes a message can take: relay, direct, local network, Tor |
| [relay_host](relay_host/) | A relay run from inside the app |
| [vpn](vpn/) | The built-in VPN |
| [files](files/), [drop](drop/) | Drive, shared spaces and folder sync, and the Drop and Share Location features |
| [wallet](wallet/), [stardust](stardust/), [souls](souls/) | The Monad wallet, Stardust and the app's points |
| [market](market/), [plugins](plugins/), [packs](packs/) | The marketplace, plugins and resource packs |

## Underneath

| Folder | What it holds |
| --- | --- |
| [ui](ui/) | Every screen, in a folder for each part of the app. [Its guide](ui/README.md) lists them |
| [kit](kit/), [appearance](appearance/), [art](art/) | Shared controls, themes and drawn artwork |
| [app](app/) | The app as a whole: its first start, whether it can be seen, keyboard commands, sounds and in-app notices |
| [desktop](desktop/) | A computer's windows, storage and link to a phone |
| [standalone](standalone/) | What lets a device run with no paired phone |
| [web](web/) | What a browser needs in place of the system |
| [core](core/) | The way into Uplink's [Rust core](../docs/development/rust-core.md), in [native/core](../native/core/) |
| [api](api/) | Uplink's local API for scripts |
| [l10n](l10n/) | The app's words, by language |
| [perf](perf/), [analytics](analytics/), [feedback](feedback/), [dev](dev/) | Measuring the app and its use of memory, usage counts, feedback and developer pages |
