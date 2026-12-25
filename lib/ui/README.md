# The screens

Every screen and panel, in a folder by the part of the app it belongs to. What a screen shows is worked out elsewhere in [lib](../), and its tests are in the same folder of [test/ui](../../test/ui/).

## The parts of the app

| Folder | What it holds |
| --- | --- |
| [shell](shell/) | The window round everything: the rail, the navigation bar, titles, notices and what a launch shows |
| [chat](chat/) | The list of conversations, one conversation, its composer and stickers |
| [people](people/) | Contacts, friend requests, profiles and safety numbers |
| [circles](circles/), [spaces](spaces/) | Circles and their settings, and one space with its threads and moderation |
| [calls](calls/) | Calls, voice channels, video tiles, recording and the soundboard |
| [inbox](inbox/), [workspace](workspace/) | Chats from other networks and signing in to them, and the Slack and Discord workspaces |
| [network](network/) | Relays, routes, the VPN and what hides your address |
| [account](account/), [settings](settings/) | Signing up, linking a device and locking the app, and the pages of Settings |
| [assistant](assistant/), [tldr](tldr/) | The Claude chat and picture making, and the summary dashboard |
| [wallet](wallet/), [shop](shop/), [market](market/), [plugins_page](plugins_page/) | The wallet and Stardust, the shop, the marketplace, and the plugins you have |
| [look](look/) | Themes, backgrounds, animated names and the shaders behind them |

## What the parts share

| Folder | What it holds |
| --- | --- |
| [common](common/) | Buttons, menus, avatars, dates and pages. [common.dart](common/common.dart) exports them together |
| [motion](motion/) | How things move, and the light and hover drawn on them |
| [command_palette](command_palette/) | Search and commands from the keyboard |
| [name_tags](name_tags/), [orbit](orbit/), [dialup](dialup/) | The drawn name tags, and the Orbit and Dial-up looks |
| [space_designs](space_designs/) | Other layouts a space can have |

A new screen goes in the folder of its part. Put a control in [common](common/) once a second part needs it.
