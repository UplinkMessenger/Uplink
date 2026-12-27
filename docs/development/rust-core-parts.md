# The parts of the move that are not begun

Working notes for whoever writes them, beside [the page on taking a part](rust-core-handoff.md), which says who has what and how. Lines are lines of logic, tests left out. This page goes away when the last part is in.

## Rules that stand in several places, to be written once

| Rule | Where it stands today | The part that takes it |
| --- | --- | --- |
| Send what was written, and give the words back if it fails | `inbox_ui`, `thread`, `hangout_screen`, the thread pages | One open chat |
| What a link, a pasted text or an invite word opens | `shell` (twice), `blend_ui`, `circle_invite`, `links`, `main`, `pending_link`, the web app, `MainActivity.kt` | One start, links and places |
| Whether something is told, and with which words | `inbox/alerts`, `chat_notice`, `desktop/notices`, `mention_alerts`, `gathering_alerts`, `friends/people`, `Notifier.kt`, `HubPeek.kt` | Notices |
| Mark all as read | the list of chats, the shell, the archive, circles | The list, then Notices |
| Who is in a circle, in which order, with which rights | the circle's page, its settings, members in a space, the shell, mentions | Circles on screen |
| A choice's default, page, meaning and whether it is shared | the settings pages, each reader of `app_state`, `shared_parts` | Settings and kept choices |
| What a file is and what may open it | `file_kinds`, `chat_text_file`, `media_menu`, `file_preview` | Files on screen |
| Five files to a friend or an assistant | `friend_files`, `claude_files` | Files on screen |
| Looking for an update, fetching it, trying again | Dart, and once more in Kotlin | App updates |
| Pairing a phone and a computer | Dart, and once more in Kotlin | The phone link |
| Google Messages | Dart, and more fully in Kotlin | Google Messages |
| How a connection to a network stands | `connection_status`, `connection_check`, the core's `check` | Sign-ins |
| The table of services and their sign-in pages | `account_helper` (`linked_account` in the clone), `sign_in_page`, `connect_apps`; for tokens `github`, `notion`, `work_settings` | What linked accounts still decide; Work links |
| Whether a plugin is on in this call or circle | the registry, and a small copy in each plugin | Plugins and the market; What plugins make of a message |
| What a pack may say | the core's `packs`, the authors' kit | Submitting and reviewing |
| Blends; paid circles; the lock; the vault; the human check | each once under `lib` and once more in its screens | one part each, screens with rules |

## 18. One start, links and places (1,810 lines)

What device this is, what starts when, what a link or notice opens, what waits until there is an account, what happens on return from sleep. Going back and forward between pages stays in Dart.

- **To switch the app, after:** The account, the profile and the shared record; The list of all chats
- **Files:** lib/main.dart, lib/desktop/{main,links,wake_watch,mac_quit}.dart, lib/friends/people.dart, lib/web, lib/ui/shell (not the update files)
- **In the core:** new src/start (order of beginning, footing, sleep and return) and src/open_text.rs (what a link, word or notice leads to)
- **Keeps:** which place was open, links and join words waiting for a sign-in, invites through an install
- **Tests:** test/desktop, test/web, test/ui/shell, test/standalone; new: 14 begins replayed as one, and every form of link in one recording
- **Risk:** Order of starting and the hand-over between phone and computer. Move one engine's begin at a time and compare the kept data after each.

### What reading its Dart has shown

**To write**
- `src/start/mod.rs`: `start(device)`, watch `footing`, `seen(away_ms)`, `away`, `network_changed`, and the turn for handing over to another tab. Device: phone, computer or page; database file, old form, old record, number base; linked, adopted, taken elsewhere; hub of the build or page. Host questions that are missing: the account's id and public key, reading a secret (`keep_secret` only writes), and the shared key with each friend (the host derives it, `routeKeys`).
- `src/open_text.rs`: text to a named place or a code. Readers that exist: `circles::links::link_in`, `circle_word_in`, `signed::add_link::AddLink::read`, `relays::address::relay_from_link`, `linked::alerts::alert_place`, `open_chat::later::chat_of`.

**Order today** (`AppCore`, `lib/net/net.dart` start, `lib/friends/people.dart`): rail, relays (`picks` false in a page), fallback, moves; chats, rooms, later (a page: `assistants_store`); then the notice of one's own move, net, friends, groups, circles. In net: `hub_device`, the account's key (`account_mine`) before any route, peers, hub link and homes, `net_begin`, `net_unlock` (again every 30 s while the store can't be read), routes off, own room, relay pass, and only then dialling.

**Easy to get wrong**
- `hub_device` is made anew when `p2p_id` is kept but the secret `p2p_node` is empty (a restored backup); the old one goes to `hub_device_was` as `<old>:<ms>`, and `p2p_id`, `p2p_card`, `p2p_told` are cleared. A store that can't be read says nothing: keep the name.
- An empty or formerly default `net_hub` means the home hub. All routes run only with `net_on` and someone to reach; else the hub alone if anything wants it.
- A computer runs on its own if it is not linked, or has its own `me_username`, unless it adopted the phone's identity.
- Failed reads: three tries 400 ms apart, then say so and write nothing. A locked keychain is not tried again by itself. Only a page whose sealed store is lost is wiped.
- Tab hand-over: routes down first, then everything written, then nothing more written.
- Links: a circle link is held (`pending_circle_link`) until set up; an add link is kept over an install (`pending_friend_invite`) only with a referral code; the clipboard is read once (`pending_clip_checked`). A newer request beats an older one still being looked up. `ghostmsg://pair/` is let go on a computer.
- Waking: a look every 10 s that is over 45 s late means sleep; then six looks redial a link that is down.

**Joins:** part 29 also owns the network's start, so agree on one place for it. `people_relay` is gone in the sending clone (`claude/wires`), so don't call it. `friends_begin` still asks the host `friend_records`; the command line can't answer that.

**Not read yet:** `usernameDue`, `appOpens`, `passTextsBy`, `watchDeskHandover`, `MainActivity.kt` from line 969, `BlendInvite` screens.

**Tests to look at:** test/desktop, test/web, test/ui/shell, test/standalone. Most dangerous: a 0.16.6 profile opened by the new order, and a restored backup.

## 19. Settings and kept choices (2,690 lines)

Today a choice's default stands with each of its readers, its page in another file, and whether it goes to other devices in a third.

- **To switch the app, after:** The account, the profile and the shared record; One start, links and places
- **Files:** lib/{app_state,store_build,site,platform_info*}.dart, lib/account/shared_parts.dart, lib/plugins/portable_sync.dart, lib/standalone/{standalone,store,bookkeeping}.dart, lib/ui/settings (settings*, eight files)
- **In the core:** new src/settings: one table of every choice (name, default, allowed values, where offered, shared or not, what it needs), and the app's record in the database
- **Keeps:** standalone.json and every choice by name; the old form still written for 30 days
- **Tests:** test/standalone, test/ui/settings, test/account; new: each of today's choices read back from a file of 0.16.6
- **Risk:** Kept data of everybody. Last of the kept things to move, because every part writes through it. Screens need a copy they can read at once while drawing.

### What reading its Dart has shown

**Names the scan leaves open, found by hand**
- `emoticons`, `pace_summaries`, `summary_language`, `stay_reachable`, `title_relay_pill`, `dev_nav_style`, `video_audio_language`, `video_subtitle_language`, `space_split_call`, `space_split_studio`, `tldr_layout_v1` (also with `:<scope>`), `analytics_share` (App Store: `analytics_store_opt_in`, off by default).
- `plugins_sync_on`, `plugins_sync`, `plugins_store`, `plugins_dev`, `plugins_floor`, `plugins_paused`, `plugins_muted`, `plugin_<id>`, `plugin_<id>_<key>`, `humancheck_<network>`, `<network>_workspaces_off` and `_hidden`.
- `net_relays`, `net_circle_fallback`, `net_moves`, `net_home`, `net_home_n`, `net_home_others`, `hub_room_at|*`, `own_room_at|*`, `p2p_*`, `me_at_<part>`, `of_<address>:<name>`, `scheduled_messages`, `pending_circle_link`, `pending_clip_checked`, `pending_friend_invite`, `name_watch`, `ldg_relay`.
- The lists in `Friends._kept`, `Circles.emptyTexts`, `OwnThings.keys`; core: `NAMES` in `circles/kept.rs`, and names kept by `net`, `people`, `friends`, `packets`.

**Rules easy to get wrong**
- A flag is on only when kept as `on`. Not kept: on, except where the call gives another fallback. `enter_sends` falls back to on for a computer, off for a phone.
- Off until chosen: `stay_reachable`, `push_to_talk`, `api_*`, `agents_gateway`, `dev_mode`, `net_lan`, `voice_gain`, `voice_music`, `voice_duck_others`, `local_ai_enabled`. `net_direct`, `net_lan` and `fs_pq` tell "never chosen" from "off".
- Not `on`/`off`: `spotify_lossless` and `*_dm_pinned` are `1`/`0`; `call_float_large` is `1` or empty; `net_hops` is `2` or empty; `soundboard_quiet` is `on` or empty.
- `text_size` counts only where `text_scale` is not kept. `voice_noise` counts only where `voice_noise_mode` is not. `setLook` changes up to six names in a fixed order.
- `standalone.json` is `prefs` (first), `buddies` (text), `rev`, `history`, `core`. The two `secret-record_*.key` files count only if their `base` is its `rev`. Unreadable: put aside. Not readable just now: refuse to start, never write over it.
- A computer beside a phone has `prefs.json` with its own overlays. Android keeps the names in its "ui" preferences, and Kotlin reads some there.

**Not read yet:** emoji set, bubble, work-app and presence values; `relay_host_*`; the shortcuts page. `claude/account` had merge conflicts when read, so take the shared names from its finished version.

**Test first:** a 0.16.6 `standalone.json` with both overlays read back whole; an older version run again within the 30 days.

## 20. Account and lock on screen (2,220 lines)

Every step of making an account, signing in by password, code, approval or words, pairing, starting over, leaving; what locks and what opens it; which step is due.

- **To switch the app, after:** One start, links and places
- **Files:** lib/ui/account, lib/standalone/welcome.dart, lib/friends/{pending_add_link,add_link,names,handover}.dart, lib/vault/vault_screen.dart, packages/crypto
- **In the core:** src/account/entry.rs (written, no call), handover.rs, src/locks
- **Keeps:** account names and keys as today (acct_*), waits after wrong tries, a waiting invite
- **Tests:** test/account and test/ui/account (32 files), test/app_lock, test/vault; vectors account_entry, account_handover, locks, vault
- **Risk:** Encryption and signing in. A step that stops half way must go on after a restart. Try on a real relay with two devices.

## 21. What linked accounts still decide (1,920 lines)

The table of services, which networks are on and in which order they start, whom one can write to there, where a reply goes, and fetching and restarting the helper programs.

- **To switch the app, after:** Other apps' chats; The list of all chats
- **Files:** lib/inbox/{linked_*,telegram,signal,whatsapp,matrix,inbox,inbox_network,inbox_models,workspaces,helper_*,cookie_paste,recap_history,workspace_layout}.dart
- **In the core:** src/linked, src/helpers (bring back helpers/store.rs), src/sign_ins
- **Keeps:** inbox_<network>_<list>, inbox_on_*, workspace_layout:*, pinned versions of the helpers
- **Tests:** test/inbox and test/ui/inbox (88 files); vectors linked, helpers, telegram, sign_ins
- **Risk:** Kept data and sign-ins to other companies. By the notes, only Discord and Slack have been tried with real accounts.

### What reading its Dart has shown

**Bring back first**, from `c90223e` (`git show c90223e:src/...`); `e00621e` deletes them and has nothing in their place:
`helpers/store.rs` (fetching the helpers, whole but for calls and the pins' form of the Mac, Windows and Linux),
`linked/lists.rs` (kept lists and who is blocked), `linked/alerts.rs`, `linked/threads.rs`, and the rest of `linked/check.rs`
(535 lines there, 182 now). The last three are for part 25.

**Where to build:** `core.linked` in `linked/accounts.rs`; `asks` and `with_helper` reach one network's helper. `src/linked/layout.rs`
already has the arranging of channels, `sign_ins::checks::Helper` the waits before a helper is started again.

**Rules still only in Dart** (`claude/inbox/inbox`), with what is easily missed:
- **Services** (`account_helper`): needed and optional cookies, features, sign-in page. LinkedIn is no longer offered, and what is
  kept of it is deleted at start. X asks for a passcode of four digits.
- **Which are on** (`inbox`): `inbox_on_<id>` is on, off or empty; empty is settled at the first start by what is kept here.
  `inbox_off_<id>` = `hand` where the person switched it off. `inbox_signout_<id>` = `waits` until a sign-out is told. Read the switch
  again after each wait: it may have changed. Starts are spaced by at most four places.
- **Blocked:** `inbox_<id>_blocked_seen` is this device's own and is never shared. Someone is unblocked only where this device saw
  the network have them before.
- **Shared lists:** `lib/chat/kept_lists.dart` joins `inbox_*` lists between devices. A search of `claude/account` for `inbox_` found no
  such join there.
- **Workspaces:** `<id>_workspaces_off` and `_hidden`, ids sorted, commas between. A muted workspace counts nothing.
- **Whom one can write to:** Slack asks each workspace's list for 6 s; a lookup is 2 to 100 characters and shows 50 at most.
- **Where a reply goes:** ids that begin `local-` or `in-` can't be answered; files in a thread, and also telling the channel, are Slack's only.
- **Helper programs** (`helper_store`, `helper_start`): checked whole before every start. Never make a new seal key while a sealed
  session is kept. Android starts them through `linker64`, and its pins have another form.
- **Recap** (`recap_history`): the same cursor twice, or "more" without one, means the history is incomplete.

**Not read:** `human_check`, `office_*`, `teams`, `google_chat`, and most of `signal`, `whatsapp`, `matrix`.

**Not tested:** everything above. Most dangerous: the switches, lists and sealed sessions that 0.16.6 left.

## 22. Me, profiles and linked numbers (2,690 lines)

**Switched in Core 3.** The profile and directory run in `src/me` with the existing `src/account/profile` rules. The app supplies local storage, the phone, the browser and RPC transport. Each change to the picture, words, links or worn pieces is offered to friends from the core. The relay and old app still read the same records.

**To test.** Reopen 0.16.6 data. Compare watch, listed, unlink and phone-route on the wire. Mix old and new devices, including paired number verification and profile clocks. Try a username taken, moved or released between relays. Run `test/me`, the people pages, callsign and cosmetics tests and the account profile, people and handles vectors.

Proving a number or account, being found, badges, what may be done with a person, and what a profile shows. The picture sizes and their steps of quality too.

- **To switch the app, after:** The account, the profile and the shared record
- **Files:** lib/me (what the account lane leaves), lib/ui/people/{me,identity_ui,own_links_ui,profile*,special_badges,username_*,verified_badge,name_on_monad,your_callsign}.dart, lib/ui/common/{avatar,dates,agent_badge,navigation}.dart
- **In the core:** src/account/profile (written) and new src/people/handles.rs (linking, listing, watching contacts, badges, referral)
- **Keeps:** verified numbers, badges looked up, who was seen, pieces owned and worn
- **Tests:** test/me, test/ui/people; vectors account_profile, people
- **Risk:** Kept data, and what is told to the relay about contacts stays exactly as it is.

### What reading its Dart has shown

**Already in the core, without a call:** `src/account/profile/*` (words, pictures, banner, notes, links, proof, worn, `usernames`, `lookups`, `accounts`). `profile/siblings.rs` does what `src/people/devices.rs` already does with calls: use the latter. `src/people` has the friends' calls that 23 needs.

**Plan that fits.** A new engine (`src/me/`; the field can't be `me`, `Core.me` is the account's id) that holds Profile, Usernames, Lookups, Badges, the handles and the asks, and speaks by `net::links::tell` on `core.net.homes.link()`.
- Hooks: `homes_at` (another link), and in `net/links.rs` `act()`: `Do::State`, and `Do::Directory` after `homes::named`. Words that others need too (`hello`, `souls`, anything with `rid`) still go on by `link_names`.
- `my_part`, `take_my_part`, `held_name`, `who_is` can be answered inside, in `people/outside.rs`, once the engine has begun.
- To ask the host: the phone a computer is paired with, the chain (`money::names`; claude/money has `name_compare`, `name_ask_holding`), whether the account's shared choices were read, the verified number for Android. Don't reuse `relay_ask`: claude/account and claude/money both have one.

**What `lib/me/me.dart` does that is easy to miss**
- After the relay's `hello`, in this order: `phone-route`, each `unlink` of `me_dropped`, the whole `watch` list in 400s, `name`; `listed` comes last, as the shared choices are read first. Hello is `{"dir","sync":2,"name"?}`, said only if something is in use or the page was opened.
- One ask at a time for each `answer:network`, else `busy`. 25 s; `check` 40, `text` and `code` 30, `follows` 90, `unlink` and `forget` 8, a sign-in 10 minutes. Errors on `check` and `code` answer who waits for `linked`. A changed connection ends all of them.
- Two askers of `name` share one ask. `Usernames` in Rust asks twice (settling, then looking).
- Where chain and relay differ, the chain wins unless its account has retired (`Moves.retired`): `Lookups::decide` lacks that check.
- Friends are told after a change of words, picture, banner, links or worn pieces by the screens (`shareProfile`), not by `Me`; never after `takeOwn`, nor for the notes.
- `badges` answers also carry the special badges (`special`, `specialNames`, `show`, `showNames`). Order: team, founder, bughunter, alpha, helper, supporter.
- `me_packs` only grows; `me_owned` and `me_special` are replaced whole.

**To test, all of it, dangerous first:** kept data of 0.16.6 read back; the relay's words on contacts byte for byte (`watch`, `listed`, `unlink`, `phone-route`); two devices, old and new; a username moved, taken or given up between relays. Dart tests: test/me, test/ui/people.

## 23. Friends, adding, inviting and blocking (1,860 lines)

**Switched in Core 3.** The friends feed supplies the kept rows. The core chooses how to reach someone, when to ask for payment, which introductions may be sent, who can be invited and how to deliver an invite. The app supplies the address book, confirmation sheets, texts, sharing and network access.

**To test.** Reopen the 0.16.6 friends list and check mixed-version devices. Exercise a paid request, refusal, failure and retry. Try one identity on several networks, a number linked to a username, blocking, and a pending invite at first verification and after a restart. Run `test/friends`, `test/invites`, the people pages and the friends, people and account invites vectors.

Finding someone, the price to reach a stranger, who can be invited and how, what blocking does on each network, vouching and introductions.

- **To switch the app, after:** Sending from friends to the network; Me, profiles and linked numbers
- **Files:** lib/friends (buddies, friends, groups, introductions, people_host, friends_host, presence, safety_number), lib/invites, lib/ui/people/{add_*,blocking,contact*,introductions_ui,invite_people,new_group,people_lookup,person_reach,username_friends,name_watch_words,vouches_ui}.dart
- **In the core:** src/friends, src/people, src/account/invites.rs
- **Keeps:** the kept JSON of friends (put together in Dart today), requests that wait
- **Tests:** test/friends, test/invites, test/ui/people; vectors friends, people, account_invites
- **Risk:** Paid requests touch money. Refusals become codes; the sentences stay in Dart.

## 24. One open chat (5,720 lines)

In three steps: a friend, number or group; another app's chat; a space. One state (kind, closed and why, banner, what the composer offers), one menu for each message, one way to send with files and give the words back where it fails.

- **To switch the app, after:** Search and emoji; Other apps' chats; Files, folder sync and Drop
- **Files:** lib/chat, lib/ui/chat (not the list, followed_topics, link_cards and translated_card), lib/ui/inbox/{inbox_ui,inbox_thread,inbox_cards}.dart, lib/ui/calls/hangout_screen.dart
- **In the core:** src/open_chat (state, menu, send, draft, files, map) and new src/text/format.rs (bold, lists, links, export)
- **Keeps:** drafts, waiting rows, bookmarks and folds of the map
- **Tests:** test/chat and test/ui/chat (97 files), test/ui/inbox, test/ui/calls; new: the state and menu of each kind of chat recorded before the cut
- **Risk:** The most used screens. Speed on every key press and on scrolling: rows and menus cross once when something changes, never while drawing.

### What reading its Dart has shown

**Plan.** Spans go in `OpenRow` (core to app), over `sent_with(words).text`, none where drawn as written. Do not add fields to `Said`: the app builds it. Names of a handed-over chat come by a turn of their own.

**Learned of the Dart**
- Formatting: `src/text/format.rs` is drafted on the core's branch `claude/format`, never compiled. It has a budget of steps and a depth of 32. Over 20,000 units: as written, links still work. Nothing in code is a link; a name is one even there. It still lacks its tests (take those of `message_format_test.dart`, `links_test.dart` and `linked_text_format_test.dart`), its lines in `text/mod.rs` and `lib.rs`, and `believed` in `spaces/message.rs`, which also takes another app's "#channel".
- Banners of a friend's or texts chat, in order: asked by a friend, offer to add, request sent, offer of encryption, plain warning, new key or offer waiting, picture message in the way, pictures not encrypted.
- Message menu, friend and texts: a pending row has Copy only. Reply, react and tip need a message that is neither on its way nor failed. Edit of a failed one sends again; of a sent one asks: correction, or this phone only.
- Message menu, other apps: reply, thread, edit and pin need `workspaceCanWrite` and a sent message; "Reply" goes where the network's reply is a thread; Delete is always there, "for everyone" by `canDeleteForEveryone`.
- Files at most: 5 with a text, 10 on another app. Friend's limit is `FileCard.mostFiles`, value not looked up.
- Sending, friend and texts: the draft is cleared at once, except for a Google group, kept until accepted. Who the friend is gets compared before and after.
- Sending, other apps: a reply is bound to account, chat and message as read, and checked before every file. A group mention asks first. A new draft, edit or reply is never overwritten on failure: then only "copy unsent text". Files that went are not sent again, nor when only the caption failed (`LinkedCaptionFailed`).
- `going.rs` has no `Network` or `Space` chat yet: (c) needs both, with blocked and slow mode. Other apps' facts are in `linked` of `claude/inbox`, not in this clone.

**To test once written.** Words, files and reply given back after a failure in each kind of chat; an account changed while files go; drafts of 0.16.6 read back; very long words.

## 25. Notices, and what the list and search still decide (2,440 lines)

One answer to "is this told, with which words, picture and sound" for friends, spaces, circles, other apps and texts, on phones and computers. Also the menus of the list, writing to someone new, and the commands on offer.

- **To switch the app, after:** The list of all chats; One open chat; The assistant
- **Files:** lib/inbox/{alerts,threads,scams,human_check}.dart, lib/standalone/{chats,chat_notice,overlay,friend_directory}.dart, lib/desktop/notices.dart, Kotlin Notifier, HubPeek, Reminders, Codes, Screenless, DartAsk, Bubbles, lib/ui/chat/{snooze_ui,compose,merged_chat_ui,report_sheet}.dart, lib/ui/inbox/inbox_selector.dart, lib/ui/command_palette/command_palette.dart
- **In the core:** new src/notices, src/linked/{alerts,lists,threads}.rs (written, left out of the lane's copy), src/list
- **Keeps:** marks of what was told, saved searches, reports made
- **Tests:** test/inbox, test/standalone, test/desktop, test/ui/command_palette, Kotlin tests of Notifier; a closed Android phone on an emulator with a local relay
- **Risk:** A closed phone: the core must run on Android with no Flutter engine. What a locked screen shows stays exactly as today.

## 26. Circles on screen (3,330 lines)

The page of a circle, its people in order with what may be done to each, settings with the reason where not, roles before and after a change, invites and blends.

- **To switch the app, after:** Files, folder sync and Drop; Calls; Wallet, Stardust, passes, locks, vault and agents
- **Files:** lib/circles (not claude*, relay_offers, sms_space, live_chat), lib/ui/circles, lib/ui/spaces/space_invite.dart
- **In the core:** src/circles (a page, its people with their rights, its settings, blends, what a link opens)
- **Keeps:** kept circles as today; people once seen in a circle; offers of blends
- **Tests:** test/circles and test/ui/circles (63 files); vectors circles, circle_record, invites, plus a new one for who is in a circle and in which order
- **Risk:** Rights must be shown and given as today. Who is in a circle goes through every room, so it is counted once in the core and sent as changes.

### What reading its Dart has shown

**Already in the core, so not to be written again**
- `circles/shown.rs`: `CircleStand` has each person's rights, rank, hue, and whether they may be put out or edited. `circle_steps`, `circle_gives`, `circle_after_step`, `circle_after_direct` answer the reviews.
- `circles/blend.rs`: `Roster`, `seal_said`, `open_said`. `circles/keys.rs`: `BlendKeys` whole. `circles/links.rs`: `Offer`. `circles/blends.rs`: the host's record. Only the engine that keeps and says them is missing (Dart's `blends.dart`); it alone keeps `circles_blends` (r, s, k, n, a, o).
- Blend words come out of a room by `At::pass` (`spaces/room/outside.rs`) and go in by `tell`, which picks the seed's key. Take them in the core only once the new engine was begun, or Dart answers them too.

**Learned of the Dart**
- `circlePeople` (`new_circle.dart` 731-905): a room is found by its seed's `hangout room` name. The owner's own id is never folded into another. Another circle's people in a blend are guests: listed, never kept as seen. An assistant's answer names only someone who wrote nothing else. It also writes (`noteSeen`, `forgetSeen`) as it is drawn; that should happen as words come.
- Order: rank, then lower-case name. The drawer's groups: owner and admins here, each role here, others here, then everyone away.
- A feed has no memory of what it said, and two screens may show one circle. Keep the last list in an engine and compare at the end of the turn, as `open_chat::follow` does. Do not read all messages each turn: keep a small line per message.
- Calls, files, read marks and group members' names are not in the core yet: the host has to tell them.
- Reviewed role changes go through only if the record is still the one that was looked at (`currentAccess`).
- Deleting a circle: `_delete` in `circle_settings.dart` ignores a refused space and leaves anyway, so it can stop half way. One change that empties the spaces, after hosted blends are ended, mends it. A guest blend is dropped there without telling its host (`leave` does tell).
- Picture: tried again with the lighter one when the record has no room. Testers' circle: asked again once after a minute, kept under `alpha_invite`.

**Not read yet**: `mayPostIn` in `circles.dart`, `link_relay.dart`, `circle_relays_ui.dart`, `role_matrix.dart`, the invite card, and the tests.

**To test first, once written**: kept `circles_blends` of 0.16.6 read back and written the same; rights shown against rights given; a blend between an old and a new version; people seen kept after an update.

## 27. A person's spaces, live chats and small pages (2,140 lines)

The list of one's own spaces and their read marks, polls, gatherings, held messages, spaces by text, and the rights that screens still work out from the old roles.

- **To switch the app, after:** Circles on screen
- **Files:** lib/voice/{channels,space_groups,mention_alerts,polls,hangout*,rooms_host,space_keys,space_facts,message_card,roles}.dart, lib/circles/{live_chat,gathering_alerts,pending_link,sms_space}.dart, lib/automod, lib/ui/spaces (not open_space*), lib/ui/chat/poll_card.dart, lib/ui/circles/live_chat_card.dart
- **In the core:** src/spaces, src/automod/second_look.rs (written, not asked)
- **Keeps:** voice_* names (archived, removed, volumes, seen and read), sms_space_*
- **Tests:** test/voice, test/ui/spaces, test/automod; vectors calls, circles
- **Risk:** Kept marks shared between phone and computer. Spaces by text need a phone to try on.

## 28. Money on screen, gifts and the shop (2,500 lines)

What may be paid, the steps and states of a payment, what is still needed, what the shop offers and what is worn.

- **To switch the app, after:** Wallet, Stardust, passes, locks, vault and agents; One open chat
- **Files:** lib/ui/wallet, lib/ui/shop, lib/ui/look/cosmetics_picker.dart, lib/souls, lib/ui/people/{souls,souls_send,referral_page}.dart, lib/ui/circles/{circle_paid,circle_pass_ui,circle_device}.dart, what is left in lib/wallet and lib/stardust
- **In the core:** src/money, new src/money/{gifts,shop}.rs with the catalogue of pieces and prices
- **Keeps:** souls_receipts, tips made, one id for each try so that nothing is paid twice
- **Tests:** test/wallet, test/stardust, test/ui/wallet, test/ui/shop; vectors money
- **Risk:** Money. Each payment is tried on the test chain by Matt or with his yes; nothing is signed by a test.

### What reading its Dart has shown

**Already in the core, so do not write it again**
- The catalogue: `src/account/profile/worn.rs` (pieces, prices, levels, `offered`, `listed`, `sold`, `level_for`, `worn_as`, `shown_as`). It lacks the pieces' names, by which the shop breaks ties in price.
- What is worn and chosen: `src/account/profile/mod.rs` (`set_worn`, `set_picked`, `set_banner`; `changes()` gives what to keep). After wearing: `people::profile::share`, `people::devices::part_changed("words")`, and the spaces are told by the host.
- Spending, linking, moving Stardust, tips paid, passes, payments, cards: `src/money`. Signed relay requests: `money/outside.rs`, `relays/request.rs` (`Base::service(hub, "souls")` for gifts).

**To write**
1. `money/gifts.rs`. Card `I sent you {n} stardust.\n[{note}\n]Stardust receipt: {32 hex}` (also reads "soul(s)" and "Souls receipt"), 1 to 100, note at most 80 UTF-16 units in one line. POST `/souls/send` {to, souls, id} and `/souls/receipt` {id}, answer at most 16 KB; the receipt must match id, count, to and from, else it counts as unreachable. Unreachable: ask once more under the same id. Relay says `chain`: go on with `What::Gift`, same id. Receipts kept in `souls_receipts` (id -> "from,to,count", oldest first, 400); a refusal is held until the app closes, a silent relay asked again after a minute.
2. **One id per try:** kept while friend and count are the same and the result is unknown, dropped after a plain refusal. Keep it in the core, so that it outlives the page and a restart.
3. What the relay said of the balance: `me_souls`, `me_special`, `me_showcase`, `me_packs` (only ever added to), `me_owned` (whole each time), `me_locked`, `me_chain`; frames `souls`, `souls-gifts`, `shop-buy`. On another official relay the count is asked of the box, at most once a minute. A watch reads engines only, never `core.kept`, so load these into the engine.
4. `money/shop.rs`. Buttons: Buy, Put on, Level up, Worn, none. No shop in a store build, nothing bought on an iPhone. Sets, lead order and the total are in shop_browser and shop_fitting_room. Check price and balance again after the person agrees; levels only in order. On the chain a level may not be in `me_owned` yet when the buy ends, so the Dart may wear the old level (from reading, not tried): wear it anew once owned.
5. Pages: `wallet_page`, `pay_check`, cards in a chat (paid, repeated, totals), choices and tally of tips, moving Stardust, referral, member passes and the owner's prices (days 1 to 3650). `pass_buy` and `pass_deposit` take no terms as shown: refuse with `Changed` where they differ. I had not finished reading tips.dart, the end of cosmetics_picker (LevelPanel) or paid_circle.dart.

**Clash when joining:** claude/account and claude/money both have a question named `relay_ask`, with other arguments. One must be renamed.

**Test first:** one id per try over a lost answer and a restart; kept names of 0.16.6 read back; two devices, old and new; a changed wallet, friend or price between review and payment. Dart tests: test/wallet, test/stardust, test/ui/wallet, test/ui/shop, and by name: test/ui/chat/perf_audit6_convlist_test.dart, test/ui/chat/thread_friend_controls_test.dart, test/ui/circles/circle_controls_test.dart, test/ui/shop/shop_test.dart, test/ui/shop/shop_browser_actions_test.dart, test/ui/shop/shop_fitting_room_test.dart, test/ui/people/souls_send_test.dart, test/ui/look/perf_audit6_glow_test.dart, test/ui/look/cosmetics_picker_actions_test.dart, test/circles/paid_circle_ui_test.dart, test/stardust/stardust_v2_test.dart, test/me/cosmetics_test.dart.

## 29. Direct, the ledger and the network's start (3,310 lines)

When two devices speak directly, what was sent and is missing, and the order in which routes start and stop.

- **To switch the app, after:** Sending from friends to the network; The account, the profile and the shared record
- **Files:** lib/net/p2p/{p2p,p2p_carrier,card,node}.dart, lib/net/{ledger,net,routes_kept,pair_room,circle_relay_places,sms_carrier}.dart
- **In the core:** src/net (new direct.rs and ledger.rs), with native/p2p linked in behind a feature
- **Keeps:** net_* choices, device cards, seven days of the ledger
- **Tests:** test/net (48 files); vectors packets and relays, plus a new one for a week of the ledger
- **Risk:** Encryption and timing. native/p2p is large (13.6 MB for a processor) and brings its own runtime: measure the size of each app before it goes in.

### What reading its Dart has shown

**What I learned (all of `net.dart`, `p2p/*.dart`, `ledger.dart`, `routes_kept.dart`, `pair_room.dart`, `circle_relay_places.dart`, `sms_carrier.dart` was read)**

- *Join in the core:* `net/board.rs` asks the host for every route without a link (`route_reaches`, `route_send` in `ask_routes` and `carry`). A route run by the core needs a branch there and a field on `Route`. Don't go by the id: today's tests in `net/tests.rs` run a host route called `p2p`. What comes goes in by `board::came` with `Way { route: "p2p", line }`; `Letter.answers` sends back on the same line. `NotSent` has no codes yet for the route's own refusals (off, too long, no device known, none reached, no line open); claude/wires has a `NotSent::words()` that must then get them too.
- *claude/wires differs from the base:* there `Core::finish()` runs `net::run`, envelopes go by kind in `net/kinds.rs` (`p2p` and `ldg` belong there), and `board::log` with `Logged` is what the ledger needs. In the base the same is told by `net_handed`, `net_answered`, `net_unopened`, `net_came`. Build on claude/wires.
- *Node id needs no host:* it is the ed25519 public key of the node key (`native/p2p/src/node.rs` `node_id`), so `crypto::curve25519::signer_public` gives it.
- *Line key:* `derive(the key in board.keys, "p2p link")`. The proof is over `"ghost-p2p link v2\n"`, from account, from node, to account, to node, the other's nonce, one's own. Whoever dialled proves first.
- *Who is a friend:* `friends.people.is_friend(id)` and `people` in state `yes` whose key makes the id. Never by address: a group's admin chooses those.
- *Relay presence, helpers, sign-in time* are in `links` (`Link::person`, `welcome.helpers`, `signed_in_at`, `hello`); `Do::Presence` and `Do::Greeted` in `links::act` are the places to hook. A hosted relay that names no helpers must not take away those in use.
- *Signing a card:* the question `sign(by, words)` is there already. Keep the secrets by `keep_secret`.

**Kept data of 0.16.6 that must be read back unchanged**

- Choices: `net_on`, `net_hub`, `net_off` (never holds p2p or lan), `net_direct`, `net_lan`, `hub_device`, `hub_device_was` (`name:ms`), `fs_pq`, `p2p_id`, `p2p_card`, `p2p_cards`, `p2p_checked` (HMAC over the exact text of `p2p_cards`), `p2p_told`, `p2p_helpers`, `p2p_helpers_only` (stays at sign-out). Secrets: `p2p_node`, `p2p_where`, `relay_pass`.
- Files outside any backup: `ldg`, `ldg.<account>`, `ldg_relay`, `used`. They are not among the choices on purpose (`kept_files.dart`), so don't use `core.keep`. I would have asked the host by one question (name, text) and been handed them at the beginning.
- `p2p_id` kept but `p2p_node` empty means the choices were restored on another device: new device name, and `p2p_id`, `p2p_card`, `p2p_told` cleared. If the store can't be read, nothing is known: change nothing.

**To test first, once written:** those files read back; an account change wipes all of `p2p_*`; a link between an old and a new version; nothing said to a friend while invisible or while the relay says they are away; Direct off while hidden behind a hop, Tor or the VPN, with the choice kept; `sum` and `dif` limits; the pause mark that starts the ledger's horizon anew.

## 30. Ways out, the VPN and the network page (1,780 lines)

Direct, by a hop, by Tor or by the VPN; how each stands and why; buying more; the page that shows it.

- **To switch the app, after:** Direct, the ledger and the network's start; Wallet, Stardust, passes, locks, vault and agents
- **Files:** lib/net/tunnel, lib/net/{socket_within,relay_rewards}.dart, lib/vpn, lib/ui/network (not host_relay*, relay_host_section, remote_relay_ui, connecting_banner)
- **In the core:** src/net/ways.rs, src/money (packs of the VPN), one way out for every HTTP request
- **Keeps:** net_tunnel, net_hop, net_onions; the vault item of the VPN; its lease
- **Tests:** test/net, test/vpn, test/ui/network
- **Risk:** Money and encryption. The little local proxy stays until no Dart code opens an HTTP connection of its own.

## 31. Nearby and radio (1,310 lines)

Finding friends' devices on the same network and speaking to a radio board. Sockets, USB and serial stay with the host.

- **To switch the app, after:** Direct, the ledger and the network's start
- **Files:** packages/uplink_routes (a repository of its own)
- **In the core:** src/net/{lan,lora}.rs
- **Keeps:** none beyond the choices net_lan and the board
- **Tests:** the package's own tests, test/net; frames of a real board recorded first
- **Risk:** Timing, and hardware: a radio board and two devices on one network to try it.

## 32. Reports, feedback, export and the local API (2,040 lines)

Reports of people, feedback, writing chats out, and the API with its sealed link.

- **To switch the app, after:** One open chat; Circles on screen; What plugins make of a message; Notices, and what the list and search still decide
- **Files:** lib/api, lib/safety, lib/feedback, lib/ui/settings/{agents_pane,api_pane,export_ui,feedback_*,performance_row,sync_watch,test_status_pane}.dart
- **In the core:** src/agents (reports.rs written), new src/api: the 55 methods on the core's own calls
- **Keeps:** tokens, reports made
- **Tests:** test/api, test/safety, test/feedback; every method's answer recorded
- **Risk:** A public form other programs use: names and shapes stay. Last of all, because it calls every other part.

## 33. Files on screen (2,910 lines)

What a folder shows and in which order, menus by rights, sending on, sharing a folder, limits of the caches. friend_files and claude_files hold one rule twice.

- **To switch the app, after:** Files, folder sync and Drop; Streaming a file
- **Files:** lib/files/ui, what is left in lib/files, lib/drop/{host,screen,street_map}.dart, lib/friends/friend_files.dart, lib/claude/claude_files.dart
- **In the core:** src/shared_files (page, menu, what a file is and what opens it, caches, folder sync)
- **Keeps:** cache-limits.json, folder sync state, unfinished uploads
- **Tests:** test/files, test/drop; vectors shared_files, shared_files_sync
- **Risk:** Kept data. A removal held for a yes must never happen by itself.

## 34. Plugins and the market on screen (3,200 lines)

One list of what is built in, added, stuck and on offer; whether a plugin is on here; adding, updating and agreeing again.

- **To switch the app, after:** Packs and the market; The account, the profile and the shared record; Search and emoji
- **Files:** lib/plugins/{registry,plugin,catalog,bundled,networks,settings}.dart, lib/plugins/pack, lib/market, lib/ui/plugins_page, lib/ui/market (not the submitting and review pages)
- **In the core:** src/packs, new src/packs/shelf.rs: the built-in plugins as data
- **Keeps:** plugin_* switches, plugins_filed, plugins_tuned, the kept catalogue
- **Tests:** test/plugins (50 files), test/market, test/ui/plugins_page; vectors packs, packs_installed, packs_market
- **Risk:** Kept switches: each stays on or off as it was. What is approved stays decided as it is today.

## 35. Submitting and reviewing plugins, and the authors' kit (3,210 lines)

A draft and its checks, the review queue and what differs from the last version. The ten files of lib that still import the kit stop doing so.

- **To switch the app, after:** Plugins and the market on screen
- **Files:** lib/ui/market/{submit_screen,my_submissions,review_*,reports_page,people_reports_page,admin_sign_in,market_forms}.dart, packages/uplink_plugin_kit, packages/uplink_plugin_sdk
- **In the core:** src/packs/{review,tool}.rs, with a command for authors built from the core
- **Keeps:** drafts
- **Tests:** test/market, the kit's own tests; the canonical hash held to one recording on both sides
- **Risk:** The signed hash must agree to the byte. The kit is a public package of its own.

## 36. What plugins make of a message (2,170 lines)

What is done as a message comes, what its words offer, when to translate, and one rule for "on in this call or circle" in place of one in each file.

- **To switch the app, after:** The list of all chats; Plugins and the market on screen
- **Files:** lib/plugins/{tag_store,conversation,notify_hush,spam,kinds,codes,quiet,strangers,cleaner,actions,replies,companies,translate,shown_store}.dart and the plugins of calls and circles (record_call, scribe, live_captions and the like)
- **In the core:** src/strangers, src/list, new src/text/offers.rs (dates, addresses, parcels, replies, companies)
- **Keeps:** tags kept for each chat, 600 translations
- **Tests:** test/plugins; new recording of dates, addresses and parcels in many languages
- **Risk:** Clearing many chats can't be undone. Tags must be there before the first picture of the list.

## 37. The call on screen, recordings and open spaces (4,290 lines)

Who is in the call and in which order, what may be done to each, which tools are offered and why one is locked. Fitting tiles to the window and handing over pictures stays in Dart (about 550 lines).

- **To switch the app, after:** Calls; Shared music, recording and spoken words; Other apps' chats; Wallet, Stardust, passes, locks, vault and agents
- **Files:** lib/ui/calls (not hangout_screen), lib/ui/space_designs, lib/ui/network/connecting_banner.dart, lib/ui/spaces/open_space_*.dart, lib/ui/inbox/spotify_panel.dart, lib/voice/{open_space,watch_together,voice_shape,recording_playback}.dart, lib/inbox/discord_voice.dart, packages/uplink_voice
- **In the core:** src/talk (view of a call, floor, Discord voice, rules of rtc)
- **Keeps:** recordings.json, volumes and tracks chosen for each person
- **Tests:** test/voice (58 files), test/ui/calls, test/ui/space_designs; vectors calls_session, calls_ringing, calls_whispers
- **Risk:** Timing. Sound levels and places on the floor do not go through a turn for each frame; the core gives the rule once, and Dart applies it.

## 38. The assistant on screen, models and pictures (2,410 lines)

Lists of tasks, prices, which device answers, choosing and fetching a model on the device. Running the model stays with the host.

- **To switch the app, after:** The assistant; Recaps, topics and the day; Sending from friends to the network
- **Files:** lib/ui/assistant, what is left in lib/claude and lib/mcp_images, lib/ai/{qwen*,local_ai}.dart
- **In the core:** src/assistant, new src/assistant/models.rs (which model, download, rest and failure)
- **Keeps:** choice of model, grants of picture services, a budget for each reply
- **Tests:** test/claude, test/ai, test/mcp_images, test/ui/assistant; vectors assistant
- **Risk:** Money: a budget must hold after a restart.

## 39. The assistant in a circle, and its browser (2,190 lines)

Who answers for a circle, limits, answers in pieces, jobs one at a time, and steering a browser over its socket.

- **To switch the app, after:** The assistant on screen, models and pictures
- **Files:** lib/circles/{claude,claude_fix,claude_notion,claude_voice}.dart, lib/claude/claude_browser.dart
- **In the core:** src/assistant/{circle,browser}.rs, the browser only on computers
- **Keeps:** questions asked in an hour, jobs under way
- **Tests:** test/circles, test/claude; the browser's talk recorded against a page of our own
- **Risk:** Money and what may be run: the allowed people and commands stay as they are.

## 40. The TL;DR page, widgets and followed topics (2,410 lines)

What fills each widget, filters, undo, the week, and one snapshot for home screen widgets on every system.

- **To switch the app, after:** Recaps, topics and the day; The list of all chats
- **Files:** lib/ui/tldr, lib/ui/chat/followed_topics.dart, Kotlin Widget* and GhostWidgets
- **In the core:** src/recaps (layout, front, widgets written)
- **Keeps:** tldr_layout_v1 and the like; the rows a widget has chosen
- **Tests:** test/ui/tldr, test/tldr, test/topics; vectors recaps, recaps_day
- **Risk:** Nothing is given to the launcher while the app is locked or previews are off.

## 41. Work links and the Discord copy on screen (1,110 lines)

Which account reads a link, which links get a card, signing in with a token, what a copy takes and how far it is.

- **To switch the app, after:** Work links; Copying a Discord server
- **Files:** lib/ui/work, lib/ui/inbox/{github_settings,github_suggestion,notion_settings,discord_cloner_screen,discord_archive_view}.dart, lib/ui/chat/{link_cards,translated_card}.dart, lib/plugins/{notion,github}.dart
- **In the core:** src/work, src/clone, src/sign_ins for tokens
- **Keeps:** choice of ledger or card, skipped apps
- **Tests:** test/work, test/ui/work, test/discord_clone
- **Risk:** Tokens stay in the host's vault and never pass through the core's kept data.

## 42. App updates (1,800 lines)

One state for looking, fetching, checking and installing, in place of one in Dart and one in Kotlin.

- **To switch the app, after:** Packs and the market
- **Files:** lib/desktop/{updates,update_*}.dart, lib/desktop/ui/update_bar.dart, lib/ui/shell/{update_banner,required_version_gate,whats_new}.dart, Kotlin Updater and UpdateChunks, macos/Runner/UpdatesChannel.swift
- **In the core:** src/update (map and putting together written; add feed, choice, states)
- **Keeps:** the package being fetched, which notes were seen
- **Tests:** test/desktop, Kotlin tests; every feed of the last ten releases replayed
- **Risk:** A fault here can stop the next update from mending it. The old way stays in the app for one release.

## 43. Hosting and managing a relay (2,880 lines)

Limits, hand-over, grants, statistics and steering a relay from afar.

- **To switch the app, after:** App updates
- **Files:** lib/relay_host, lib/circles/relay_offers.dart, lib/ui/network/{host_relay*,relay_host_section,remote_relay_ui}.dart
- **In the core:** new src/hosting; the relay itself stays the Dart program of services/relay
- **Keeps:** relay_host_* choices, paired relays (relay_remote), history of a month
- **Tests:** test/relay_host, the relay's own tests; signed requests held to one recording
- **Risk:** 580 lines are shared with the program Uplink Relay. Signed forms stay to the byte.

## 44. Signing in to the networks, on screen (800 lines)

Which apps and ways in are offered here, the step, what is asked, the warning, when a code runs out.

- **To switch the app, after:** Sign-ins: approvals, codes and checks
- **Files:** lib/ui/inbox/{connect_apps,connection_status,inbox_signin_*,inbox_link_code,phone_code_window,discord_profile_check,sign_in_asks,gm_web_screen,rcs_setup,gm_guide_screen}.dart, lib/inbox/{sign_in_page,discord_oauth}.dart
- **In the core:** src/sign_ins (written): one state for each sign-in
- **Keeps:** tokens and cookies in the host's vault
- **Tests:** test/inbox, test/ui/inbox; vectors sign_ins, sign_in_vectors
- **Risk:** Real accounts are needed to try it; Discord and Slack first.

## 45. Slack and Discord workspaces (1,630 lines)

The arranged list of a workspace, what may be done in a channel or group, collections and what a plugin may do there.

- **To switch the app, after:** Other apps' chats; What linked accounts still decide; The call on screen, recordings and open spaces
- **Files:** lib/ui/workspace, lib/plugins/{workspace_access,workspace_collections,human_check}.dart, lib/ui/inbox/{group_drawer,group_members,sms_space_ui}.dart
- **In the core:** src/linked/{workspaces,layout,rules}.rs
- **Keeps:** own sections and collections, 50 saved messages, grants of 15 minutes
- **Tests:** test/ui/workspace, test/ui/inbox; vectors linked
- **Risk:** Rights differ for each account and network; a menu must not offer what is refused.

## 46. Themes, keys, kept files, usage and the log (2,990 lines)

Which look is worn, shortcuts and their clashes, what plays when, what is counted, and how a computer writes its files.

- **To switch the app, after:** Settings and kept choices; Small pieces: games, notes, usage queue, theme codes
- **Files:** lib/appearance, lib/ui/look (not cosmetics_picker), lib/app/{keys,sounds,first_start,keep_running,island_notice}.dart, lib/desktop/{store,profile,private_*,system_vault*}.dart, lib/analytics, lib/perf, lib/dev
- **In the core:** new src/look (codes, saved themes, limits of own CSS), src/settings for keys and sounds, a file each for usage and the log
- **Keeps:** saved themes, the keys choice, the usage queue, files of a computer
- **Tests:** test/appearance, test/desktop, test/analytics, test/perf; every code of a theme that was ever shared
- **Risk:** Kept data on Windows and Linux, which can only be tried on real machines.

## 47. The phone link, and the phone's texts on a computer (3,410 lines)

Pairing, finding each other, changing keys, and about 80 questions a computer asks its phone. Written twice today, in Dart and Kotlin.

- **To switch the app, after:** The list of all chats
- **Files:** lib/desktop/{link/*,desk_stamp,remote,cache,desk_texts,own_calls}.dart, lib/desktop/ui/{wizard,qr}.dart, Kotlin Desk, DeskService, DeskSession, DeskCrypto
- **In the core:** new src/pair (both ends in one), src/chats and src/list for what the computer holds
- **Keeps:** the pairing, texts held on the computer, sends that wait for the phone
- **Tests:** test/desktop, desk_vectors.json, Kotlin tests; an emulator and a Mac
- **Risk:** A pairing must outlive the change: old and new must speak to each other for a while.

## 48. Google Messages (1,560 lines)

Its lines, doubled chats, which message is which text, names of businesses. The Kotlin is the fuller one and is what to record.

- **To switch the app, after:** The phone link, and the phone's texts on a computer
- **Files:** lib/desktop/gm_web.dart, lib/gm, Kotlin GmWeb, GmBridge, GmReading, GmGroup, RcsBusiness
- **In the core:** src/helpers/google.rs, src/linked
- **Keeps:** gm_bridge.db with its numbers for conversations
- **Tests:** test/gm, Kotlin tests; vectors helpers
- **Risk:** The two sides number chats differently: one numbering, with the old one taken in.

## 49. The phone's own texts (3,110 lines)

Joining Android's rows with friends' and Google's, writing and reading picture messages, when to try again, encryption by text.

- **To switch the app, after:** Google Messages; Settings and kept choices
- **Files:** lib/sms.dart, lib/desktop/desk.dart, Kotlin MainActivity, Store, LocalTexts, Groups, Friends, Messaging, Pdu, Mms*, E2e*, NetSms, Backgrounds, Arriving
- **In the core:** new src/texts (list and page, picture messages, keys in texts), src/chats
- **Keeps:** marks beside Android's own store of texts, the state of keys with each number
- **Tests:** Kotlin tests, test/chat; picture messages of several carriers recorded; an emulator, then one real phone
- **Risk:** Carrier charges for a text sent twice; kept data. SmsManager, receivers, alarms and the system's store of texts stay in Kotlin.

## What a new UI would still miss

Today the core offers 129 calls that answer at once, 303 turns, 17 feeds and 7 watches, and asks its host 103 questions. When all that is in hand has landed it will ask about 185. The names below are proposals in the style of those that exist.

### The way in

| Missing | What it is |
| --- | --- |
| `start(device)` | One turn in place of 14 (`chats_begin`, `rail_begin`, `net_begin`, `friends_begin`, `circles_begin` and the like) and of the order Dart runs them in. It is told what the device can do and where its files are |
| `footing` (watch) | Nobody here, waiting for another device, signed in, can't read what is kept, in use elsewhere |
| `seen` and `away` | The app came to the front, or is put away; the network changed |
| `account_make`, `account_sign_in`, `account_sign_in_words`, `account_code`, `account_let_in`, `account_leave` | `src/account/entry.rs` has the steps, but no call reaches them |
| `sign_in` (watch) | The step, what is asked, why not, and until when. The same for a network's sign-in |
| `account` (watch) | Name, devices, what is on, which step is due |
| `open_text(text)` | What a link, pasted text, word or notice leads to, and what is asked first |
| The host in Rust | `src/running.rs` is private and only Dart has a host (`dart/lib/src/running.dart`, 216 lines). A Rust program needs the same: take in a parcel, wake in time, open again after a fault |
| More languages | `src/bindings.rs` writes Dart only. Swift and Kotlin need the same from the same table |
| A kit for the host | Sockets, key store, files, timers and one HTTP question, written once for each system and not inside Flutter |

### What screens are drawn from

| Missing | What it is |
| --- | --- |
| `chat_list(tab, typed)` (feed), `badges` (watch) | One list of friends, texts, other apps, assistants and spaces, with its tabs, sections, preview and unread. `src/list` has the rules and no call |
| `list_read_all`, `list_archive`, `list_pin`, `list_mute`, `list_undo` | The deeds of the list for any kind of chat |
| `open_chat_state` (watch) | Kind, closed and why, banner, who may be called, what the composer offers |
| `message_menu(chat, id)` | What may be done with a message, as codes |
| `send(chat, draft)` | One way to send for every kind of chat, with files, a reply and what comes back if it fails. Today each kind has its own |
| `notice` and `notice_gone` (questions), `notice_pressed` | What to tell, with words, picture, sound and time |
| `circle_page`, `circle_members` (feeds), `circle_may` | A circle with its spaces and unread counts, its people in order, what may be done to each and why not |
| `settings(page)` (feed), `setting_set`, `choices` | Every choice with its default, values, state and why it is hidden, and a copy that is read at once |
| `person(id)` (watch), `find_person` (feed), `me_set` | What a profile shows and offers; looking someone up on every network |
| `spaces_mine` (feed), `polls`, `held` | One's own spaces with their marks; messages that wait for a moderator |
| `call_view` (watch), `call_do` | People in order, what may be done, which tools and why one is locked |
| `files_page` (feed), `file_menu` | A folder as it is shown, sorted and filtered |
| `plugins_page`, `market_page` (feeds), `plugin_is_on` | What is there, on, stuck and on offer |
| `wallet_page`, `shop` (watch, feed), `pay_check` | Balances, steps of a payment, what is still needed, what can be bought and worn |
| `day_page` (feed), `widget_rows` | The TL;DR page, and rows for a home screen widget |
| `ways` (feed), `way_out` (watch), `hosting` (watch) | Routes and how they stand; hop, Tor or VPN; a relay of one's own |
| `text_spans` with each row | Bold, lists, links and spoilers already read, so that each UI only draws them |
| `app_update` (watch), `update_look`, `update_go` | Where an update stands |
| `export_chat`, `report`, `feedback` | Writing a chat out, and telling the people who look after the app |
| `api_answer(method, given)` | The local API's 55 methods over all of the above |
| A list of codes with their English | The core says codes. Which sentence belongs to a code is in Dart. The translations are plain files (`assets/l10n`) and could be shared if that list were a file too |

### Questions that have to go

A host should be asked for links to the device and for nothing else. About 45 of today's 103 ask for a rule or for data that Dart keeps:

- **Spaces and circles:** `room_admits`, `room_pass`, `circle_joined`, `read_access`, `ask_invite_word`, `circle_relays`, `circle_ask`, `circle_hop`
- **Moving and routes:** `may_move`, `relay_use`, `route_reaches`, `route_send`, `link_given`
- **Friends:** `friend_records`, `friend_set`, `friend_offer_keys`, `friend_notice`, `may_introduce`, `friends_here`, `handing_over`, `who_is`, `say`, `held_name`
- **Groups and texts of the phone:** `groups_kept`, `group_draft`, `group_member`, `group_save`, `group_text_*`, `group_note`, `phone_text_*`
- **The account:** `device_vouch`, `devices_listed`, `own_kept`, `my_part`, `take_my_part`, `my_words_due`
- **Later and read:** `planned_due`, `snooze_over`, `spaces_read_marks`, `space_read`

The lane that sends from friends to the network takes ten of the 103 away (`handing_over` and `own_kept` among those above). The others need the account, the settings and the phone's texts to be inside.

### The proof

**A command line, `uplink`, in a folder of its own in the core's repository (`native/core/cli`).** It uses the core, a WebSocket library and nothing else of Uplink. No Dart, no Flutter.

```
uplink make NAME            makes an account
uplink in NAME              signs in, and says which code to compare
uplink chats                the list, with unread counts
uplink read CHAT            the newest messages
uplink send NAME WORDS      sends, and says when it arrived
uplink listen               prints what comes
```

Its host is small: a WebSocket, a clock, a folder for the database, a file for the keys (only for tests), and the terminal.

**The test,** in the core's CI, against `services/relay` started on 127.0.0.1:

1. Two copies in two folders make an account each.
2. They add each other as friends.
3. One sends, the other lists its chats, sees one unread, and reads the message.
4. The first sees that it arrived.
5. The second is stopped while three more are sent, starts again, and has all four once and in order.
6. A third folder signs in to the first account, is let in by the first, and gets the conversation.

**It passes only if the program holds no rule.** Three things say so: every question it answers is a socket, a file, a key, a time or a line on the terminal; any other question ends the run and prints its name; and the program stays under 800 lines. The count of questions it can't answer is the honest measure of what is still in Dart. For these six steps it should be nothing.

**When:** after "Sending from friends to the network", "The account" and "One start" are in. Until then the same program can start with one step (`chats` over a folder that was made by a test) so that the Rust host is written early.

**What it doesn't prove:** the door in C, the generated code and a real screen. So a second proof follows it: Swift written by the generator and one Mac window with the list, a chat and a field to write in, on the same test relay. After that, add one page to the command line with each part that lands (`circles`, `files`, `call`, `settings`), and a part is only done when the program can show it.
