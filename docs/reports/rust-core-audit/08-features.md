# The assistant, summaries, plugins, money and the small parts

This is what sits on top of messaging: the Claude and Codex chats, the local API, summaries and followed topics, plugins and the Marketplace, the wallet, Stardust, the app lock and the vault, and the small parts (settings, start order, usage counts, the note, emoji, games, GitHub and Notion). It is 68,992 lines of Dart (`wc -l`, the branch on 25 December 2026), of which about 42,000 could leave Dart. The second number is an estimate, since many files split. The most useful thing to know is that very little of this is slow. Two jobs may hold up the screen, sorting texts by rules and counting the day for TL;DR, and neither has been timed on a real account since it last changed. The rest moves so that there is one copy of it, or so that a second face can use it. The rules go first, since they need no storage or network and have shared test tables. The wallet, the packs and the task runner go late.

| Part | Lines | Where |
| --- | ---: | --- |
| Assistant, agents, MCP pictures, API | 9,661 | `lib/claude`, `lib/agents`, `lib/mcp_images`, `lib/api` |
| Summaries, TL;DR, topics, automod | 9,868 | `lib/ai`, `lib/tldr`, `lib/topics`, `lib/automod` |
| Money, lock, vault, Marketplace | 11,593 | `lib/market`, `lib/packs`, `lib/stardust`, `lib/wallet`, `lib/vault`, `lib/app_lock` |
| Plugins, with the kit and the SDK package | 19,282 | `lib/plugins`, `packages/uplink_plugin_kit/lib`, `packages/uplink_plugin_sdk/lib` |
| Small parts | 18,588 | 17 small folders, `main.dart`, `app_state.dart`, `sms.dart` and six short files |

`lib/me` is in the account chapter. Four pieces are calls in `native/core` already, with no Dart copy left: stickers, pictures for the assistant, where a chat's sections begin and end, and the cutting of long messages for the week's batches. The batching itself is still Dart (unit 5).

## The units

| # | Unit | Lines it replaces | Why | Size | Needs first |
| ---: | --- | ---: | --- | --- | --- |
| 1 | Message rules | 1,877 | speed and one copy | M | nothing |
| 2 | Automod | 1,612 | one copy | M | nothing |
| 3 | Chain and lock primitives | about 776 | one copy | M | the core's crypto |
| 4 | Certificates and sealed reports | about 1,030 | one copy | S | P-256 signing |
| 5 | Summary text rules | about 704 | another UI | M | nothing |
| 6 | Settings and start | about 575 | another UI | M | store, scheduler |
| 7 | Assistant record and model client | about 2,540 | another UI | L | store, own-device room, HTTP |
| 8 | Sections and filing | about 640 | speed | M | 1, conversation store |
| 9 | Kept sentences, topics and the day | about 6,317 | speed | XL | 5, 6, networks, spaces |
| 10 | Wallet, payments and Stardust | about 4,250 | another UI | L | 3, HTTP, account keys |
| 11 | App lock and vault | about 1,631 | another UI | L | 3, secret store |
| 12 | Packs, plugin sync, Marketplace | about 8,964 | another UI | XL | 1, 4, 6, 8, account |
| 13 | Task runner, agents, API, pictures | about 5,390 | another UI | XL | 4, 7, circles |
| 14 | Small clients | about 6,672 | another UI | L | HTTP, 6 |

A figure without "about" is counted, by whole file or up to the line where the plugin or its widgets begin. The rest are the readers' splits. They add up to about 42,980, of which 985 lie outside this part (Kotlin, `lib/inbox/scams.dart`, the note's package).

## What costs time today

All of this runs on the UI isolate. The order is worst first, judged from the code. Only figures with a source are measurements.

| # | Path | When | What it does | How it is known |
| ---: | --- | --- | --- | --- |
| 1 | First sorting of texts from people who are not contacts (`lib/plugins/tag_store.dart:74-119`) | At every start, since tags live only in memory, when a plugin is switched, and at every change of a sorting plugin's own choices (`registry.dart:109`, `:479`) | Up to about 265 patterns a text (248 for Kinds, 15 for Spam, 2 for codes), fewer where a kind takes it early, compiled at first use. The list comes in lots of 40, then 250 (`lib/chat/conversation_feed.dart:39-40`); each lot does at least 64 texts at once with no time limit, the rest in 2 ms slices. A slice that changes a tag sorts and draws the list again | Counted, not timed. A contact's text costs only the code check |
| 2 | The list's own build (`lib/ui/chat/conversations.dart:978-1008`, `lib/plugins/list.dart:257-263`) | Each build of Messages | Gathers the facts of every network chat and sorts by rules those it has not kept, with no slices | Read, not timed |
| 3 | The TL;DR count (`lib/tldr/tldr.dart:1260`) | Up to 2 s after news, and each minute while the dashboard is up | Walks every shown chat of every signed-in network, then keeps 60 cards | 21 to 32% of the UI thread's busy time in one profile of a real Mac on 0.15.14. Changed since, not measured again |
| 4 | Automod over a space's history | On opening a space and on a change of rules | One check a message, one more for a quote with words. The word list (96,333 bytes) is decoded at the first | Counted, not timed |
| 5 | Preparing chat maps ahead (`lib/topics/chat_map_warmup.dart:199-337`) | After news | Looks at 12 chats of each network and hashes the newest 400 messages of up to 8 spaces | One map of 5,000 messages took 8.9 ms (test build, noisy). The warm-up is not timed |
| 6 | The mark for translated words (`lib/plugins/shown_store.dart:46`) | Each incoming bubble at each build, even with Translate off | Walks every choice kept, 656 in one real profile | Counted. Remembering the mark in Dart cures it |
| 7 | An assistant task's file (`lib/claude/claude_runner.dart:173-179`) | Each start and reply, on the computer that runs it | Decodes the whole kept conversation, up to 16 MB of pictures | Read, not timed |
| 8 | A command's output (`lib/claude/claude_agent.dart:934-961`) | Each piece of output | Joins and searches all of the output again, so the cost grows with the square of its length | Read. Searching only the end cures it in Dart |
| 9 | Paid posts (`lib/circles/circles.dart:1091`, `paid_circle.dart:275`) | Each post in a paid circle | Signs, or recovers a signer, on secp256k1 | Not timed. On P-256, Dart takes 2.6 ms to sign and 1.1 ms to verify, Rust 0.03 and 0.10 ms (timed for this audit, compiled, on a quiet Mac). Few circles use it, on a test network |

Smaller, and only read: screenshots and finished pictures decoded from base64 (`claude_browser.dart:773`, `lib/mcp_images/mcp.dart:291`), and a vault that opens every item to draw its list (`lib/vault/vault.dart:210`).

Three waits are not work, and Rust would not shorten them:

- A wallet-approved pack makes a phone's start wait up to 3 seconds for a chain read (`lib/plugins/pack/installed.dart`). The phone should start it early, as a computer does (`lib/desktop/main.dart:300`).
- Working out a transfer waits for two rounds of questions to the chain for a coin (three where the address holds code) and three for a token (`lib/wallet/own_wallet.dart:104-131`), and the send is one more (`:163`), each question on a new connection (`rpc.dart:251`).
- With the Games plugin on, a program is started every 30 seconds to list what is running (`lib/games/game_sense.dart:125-130`).

**Speed is not a reason to move** money, the Marketplace, packs, the local API, GitHub and Notion, usage counts, the note, emoji search, link previews or the assistant's record. The model already runs natively on a worker, and the PIN's hash on another isolate (never timed).

## What moves into the core

The core today only answers requests: no events, no mirrors, no host services. Units 1 to 5 fit it as it is. From unit 6 on they need all three, and **no HTTP may move before the core leaves the device the same way the app does**, since `HttpOverrides.global` (`lib/main.dart:155`, `lib/desktop/main.dart:173`) is what puts every request in the tunnel.

English sentences and translated words stay in Dart throughout. The core answers with codes, ids and values.

### 1. Message rules

**What.** Finds a sign-in code, sorts a text into a kind, judges spam and scams, decides what must not notify, and finds the actions, dates, quick replies, promises and companies in a message's words.

**From.** `codes`, `kinds`, `spam` and `strangers` in `lib/plugins` up to their plugin classes, `notify_hush.dart` and `lib/inbox/scams.dart` (1,005 lines); `actions`, `replies`, `companies` and `translate` likewise (696); `NotifyHush.kt` (164) and `otp` in `Notifier.kt` (12).

**Interface.** `classify(facts[], choices)`, `sign_in_code(text)`, `judge_spam(facts, tuning)`, `hushes(text, choices)`, `words_of(text, now)`, and `kinds()` with ids and defaults. All pure. From the host: local time. Android's message receiver has to load the core and read the choices with no Flutter running.

**Must stay.** Codes, then Kinds, then Spam. Filing by hand comes first and "never" beats "always". No rule hushes a sign-in code. Only the person's own filing does: a conversation they moved into a hidden kind stays silent whatever is in it (`NotifyHush.kt:105-109`). The first lot is sorted before the first frame. The App Store build leaves these rules out. Choice names stay: `plugin_<id>_<key>`, `plugins_filed`, `plugins_muted`, `filter_<kind>`, `notify_hush`.

**Watch.** The patterns look behind and ahead, which Rust's `regex` does not do. Use `fancy-regex`, with a `RegexSet` made without the edges as a first pass that rules most texts out at once. `companies.dart:196`, which always tries all 196 patterns, can leave early the same way.

### 2. Automod

**From.** `automod.dart` (1,439), `automod_lexicon.dart` (5) and `automod_signed.dart` (168). About 175 lines of plain types stay in some form. The relay's byte-for-byte copy (1,444) goes only if the relay may load the library.

**Start from the SDK's Rust**, `core/src/automod.rs` in its repository (2,423 lines with tests), which is held to the same test table. It must be split from a crate that brings `tokio` and `rustls` before it builds for a browser, and it lacks the app's store of compiled own words (`automod.dart:1164-1250`).

**Interface.** `check(text, rules)`, `check_name(name, rules)`, `text_of(message)`, `rules_open(signed)`, `rules_sign(rules, key)`.

**Must stay.** The signed words; which rules replace which (epoch, version, then the highest signature); the order of reasons; and `automodTextOf` (`lib/voice/hangout.dart:4202`), which must move too so the same words are judged.

A Dart fix for today: `automodChanged` (`hangout.dart:2457-2464`) saves the held list once for each message still held, where once at the end would do.

### 3. Chain and lock primitives

**From.** `eth_tx.dart`, `wc/curve25519.dart`, `wc/wc_crypto.dart`, `totp.dart` (591 lines whole), with parts of `stardust_voucher.dart` and `security_key.dart`. New crates for the core: `k256`, `argon2`, `sha3`, `chacha20poly1305`, `x25519-dalek`, `ed25519-dalek` and `sha1`, and the `ecdsa` feature of `p256`. The VPN also uses `curve25519.dart` (`lib/vpn/vpn.dart:533`) and has to move to the core's call before that file can go.

**Interface.** `keccak`, `k1_sign`, `k1_recover`, `typed_hash`, `tx_encode`, `x25519`, `ed25519_sign`, `totp`, `key_answer_ok`. All pure.

**Must stay.** The path `m/44'/60'/0'/0/1`, the same signature for the same hash (RFC 6979), low `s`, a recovery id of 27 or 28 where one is carried, and typed data checked field by field.

### 4. Certificates and sealed reports

**What.** An agent's certificate, a message's proof of who sent it, revocations; feedback to the relay and an abuse report sealed to a circle's moderators.

**From.** `lib/agents/agent.dart` (629, about 560 goes), `feedback_api.dart` and `abuse_report.dart` (547, about 470 goes). It also brings the one way to sign a request to the relay, now written in at least eight places.

**Interface.** `delegation_sign`, `attribution_valid`, `revocation_verify`, `report_seal`, `report_open`, `signed_request(path, body)`. From the host: random bytes, the clock, the identity key.

**Must stay.** The words that are signed, names cut by UTF-16 units as Dart counts them, the report's version byte 1 and its 34,000 bytes.

### 5. Summary text rules

**What.** Makes the exact lines a model is given, in parts, and checks what comes back.

**From.** `summary_prompt.dart`, `chat_plan.dart`, `chat_topics.dart` without its asking half (about 190 lines), and `WeekBatch` in `tldr_week.dart:5-83`. The sections are a core call already, but Dart still prepares what that call is given (`chat_topics.dart:188-250`) and makes the chunks.

**Interface.** `chat_sections(marks)`, `chat_chunks(marks)`, `recap_input(kind, lines)`, `recap_check(answer, lines)`, `summary_key(kind, lines, language)`.

**Must stay.** A summary is shared between a person's devices by the SHA-256 of `['recap-v1', kind, lines, language?]`, so the input must be the same byte for byte in old and new versions: sections of 4 to 18 messages, a 20-minute pause, chunks of 3,200 graphemes with 900 a message, week batches of 1,400 bytes and 20 lines. Graphemes are cut as Dart's `characters` cuts them.

### 6. Settings and start

**From.** About 150 lines of `lib/app_state.dart`, 330 spread over `lib/main.dart`, `lib/desktop/main.dart`, `lib/web/app.dart` and `lib/app/bubble.dart`, and 95 of pacing. Few lines are saved. The gain is that later units can read a choice, and hear that it changed, without Dart.

**Interface.** `settings_all`, `settings_set`, `settings_flush`, `open(host, profile)`, `app_seen`; events `SettingsChanged`, `BootStep`.

**Must stay.** A choice reads back at once. Setting the same value does nothing. The tunnel stands before the first connection and the lock before the first page. A store that cannot be read is never written over. Names are not a fixed list, and some defaults depend on the platform. On Android 14 Kotlin files open the same record, so it stays where it is until they move.

### 7. Assistant record and model client

**What.** The synced chat of tasks and replies, and the loop that talks to a model.

**From.** `claude_dm.dart`, `claude_network.dart`, `claude_files.dart` (about 960 goes) and `claude_agent.dart`, `openai.dart`, `local_models.dart` (about 1,580).

**Interface.** `assistant_write`, `assistant_stop`, `assistant_archive`, `assistant_mark_read`, `tasks(filter)`, `thread(task)`, `model_turn`, `model_cancel`; events `TaskChanged`, `TaskDoing`. From the host: HTTP, clock, random bytes, API keys from the keystore, files.

**Must stay.** The short names in the packets and in `claude_dm` and `codex_dm`; the newest time wins; a reply opens a finished task again; what a task is doing right now is sent live only; one task runs on one computer; a conversation only grows, with the same tools and system text, so the provider's cache holds; an open tool call is answered before the next request.

**Gain on the way.** The whole chat is one JSON text, written again at each kept change (`claude_dm.dart:523-527`; 303 KB and 170 KB in one real profile). Rows in the core's store would write one message.

### 8. Sections and filing

**What.** Which section each conversation is in, the counts beside them, and what is quiet. About 450 lines of `list.dart` and `registry.dart` and 190 of the rest.

**Interface.** `sections()` as a mirror with a version, `file(thread, section)`, `retune()`; event `SectionsChanged`. Tags are kept in the store beside the conversation, under a number for the rules and choices they were made with, so a start sorts nothing again. That is the cure for path 1.

**Must stay.** A network chat's number comes from Dart's `String.hashCode` (`list.dart:191`). It is saved in `plugins_filed`, so the core must work out the same number.

### 9. Kept sentences, topics and the day

**What.** One store and one queue for what a model has written, in place of about six stores and seven queues; followed topics; the TL;DR day and week; the automod's second look (`automod_ai.dart`).

**From.** Eight files under `lib/ai` and `lib/topics` with the asking half of `chat_topics.dart` (1,975 lines), `followed_topics.dart` and `topic_suggestions.dart` with their data (1,412), and `lib/tldr` without the layout (about 2,600). The rules in `lib/ui/tldr/tldr_activity.dart:34-75` go too.

**Interface.** `want(kind, input, priority)`, `cancel`, `day(scope)`, `week_scan`, `follow`, `topics()`, `suggestions(topic)`; events `SentenceReady`, `DayChanged`, `WeekProgress`. Cards carry ids, never live objects. From the host: a **model service** (Apple's, Gemini Nano or llama.cpp, all outside the core), and the translated words that go into a model's input.

**Must stay.** Nothing is fetched for the day. Discord history is never loaded ahead. Sign-in codes never enter a followed topic. A cancelled question stops within 250 ms. **Do not add a new kind of key to the `activity` names in `lib/standalone/bookkeeping.dart:48-52`**: older versions do not start when they meet an unknown name in that file (`lib/desktop/store.dart:411`). The marks in the same file do not have this limit (`:95-106`). New sentences belong in the core's own store.

### 10. Wallet, payments and Stardust

**What.** Amounts and their words, payment cards, chain reads, the built-in wallet, Stardust, paid requests, and last WalletConnect.

**From.** Most of `lib/wallet` and `lib/stardust` less unit 3. 48 lines of translated sentences stay.

**Interface.** `amount_parse`, `card_read`, `payment_follow`, `wallet_quote`, `wallet_quote_call`, `wallet_send`, `wallet_sign_digest`, `stardust_spend`; events `PaymentState`, `SpendDone`. The recovery words stay in the core's account part and never cross to Dart.

**Must stay.** Two ways to the chain that must not be merged: payments ask through the relay (`rpc.dart:243`), names and the review team are read straight from Monad (`lib/me/name_chain.dart:281-284`). Also the exact texts of cards and tips, a pending payment saved before the wallet app is asked, and the signed words `ghost-stardust v1`.

### 11. App lock and vault

**What.** The state of the lock, its PIN, code and key; the vault's items and shares. About 664 lines of the lock and 967 of the vault.

**Interface.** `lock_load`, `lock_pin`, `lock_code`, `lock_key`; `vault_open`, `vault_list`, `vault_reveal`, `vault_save`, `vault_share`; events `LockState`, `VaultChanged`. From the host: the keystore, fingerprint and security-key prompts, a clock.

**Must stay.** Lock records v1 and v2, a wait that lasts across starts, `app_lock_hide` for Android's side, one lock state for each Flutter engine (a bubble is a second one, `lib/app/bubble.dart:54`), the vault's slot order and its 8 MiB.

### 12. Packs, plugin sync and the Marketplace

**What.** The rules a plugin pack is checked by (3,780 lines, most in the kit), the store of installed packs (1,678), the synced list and portable documents (about 1,500), the Marketplace (2,006).

**Interface.** `pack_check(bytes)`, `pack_install`, `pack_run(pack, facts)`, `plugin_switch`, `sync_topic`, `market_refresh`, `market_submit`; events `PackChanged`, `SyncChanged`, `MarketNews`.

**Must stay.** Canonical JSON with keys in UTF-16 order and whole numbers, the order of the install checks, `ghost-market v1`, and the rule that the newest switch wins, then on, then the higher version.

**Watch.** Plugin authors and the kit's command line use its Dart. Unless they get a built core, only about 350 lines of the pack rules can be deleted. All writers of one account record must move at once.

### 13. Task runner, agents, API and pictures

**What.** Running an assistant's task on a computer with its shell, editor and browser (about 2,013); agents and their speaker (744); the API (1,654); pictures from MCP servers (979).

**Interface.** `runner_configure`, `task_stop`, `agent_create`, `agent_revoke`, `image_generate`, `api_serve`; events `TaskNeedsPerson`, `ApiState`.

**Must stay.** The API's 55 method names as version 1. The API cannot go first: each method calls the part it speaks for, which is Dart until that part moves. `lib/circles/claude_fix.dart` builds on `ClaudeAgent.work` and `ClaudeShell`, so those stay until it moves.

### 14. Small clients

The usage queue (600), the note with its package's merge (1,092), emoji, palette and saved search (610), games, music and processor readings (897), GitHub and Notion (1,001), the copy of a Discord server (1,293), link previews (331), workspace sources (372), a recording's destination (136), theme and look codes (about 340). Each is independent and can go when its folder is being worked on. **Must stay:** the note's merge ids made from its parents, usage schema 3 with off meaning an empty queue, codes `GT1` and `GT2`, and the Discord archive's v1.

## What stays in Flutter or with the system

- **All drawing and motion:** `lib/ui`, `lib/kit` (2,937), `lib/art` (462), plugin cards and settings pages, the TL;DR's layout (`tldr_layout.dart`, 347).
- **Words:** `lib/l10n` and every sentence a person reads.
- **Style sheets** and a person's own CSS.
- **Naming pages and buttons for usage counts** (about 800 lines of `analytics.dart`), which reads the widget tree.
- **Plugin slots**, since they return widgets.
- **The system's own:** Apple's model, Gemini Nano, ML Kit, fingerprint and key prompts, file pickers, sound.
- **llama.cpp and its files** (`qwen*.dart`, 876 lines), until a second face needs a model.
- **`call_media.dart`** (232), until voice moves.

## Said more than once

| What | Copies | Where they differ, and which is right |
| --- | --- | --- |
| Automod engine | Six: app and relay Dart (the same byte for byte), the SDK's Dart, Rust, Go and TypeScript | The word list agrees (673 terms). Keep the Rust one, with the app's store of own words added |
| Kinds and Spam | Dart, and about 100 lines of Kotlin | Dart's Kinds judges spam by the standard tuning (`kinds.dart:446`), Kotlin by the person's own. Kotlin is right in my view: one tuning everywhere |
| Sign-in code | `codes.dart:21-31`, `Notifier.kt:341-352`, the kit's `format.dart:137-147` | The kit's is wider on purpose. The first two should be one |
| Keccak, secp256k1, typed data, transactions | App and relay, 582 lines on the relay's side | Only the relay takes an address in any case. Its package has no dependencies on purpose |
| Signing a hash | `eth_tx.dart:103-126` and `account_crypto.dart:168-182` | The same steps with a different shape of answer. Keep the second |
| Marketplace rules | Kit and relay: 347 lines the same byte for byte, about 300 more written differently | `market_pack.dart` on the relay is a second writing on purpose |
| A signed request to the relay | At least eight, among them market, Stardust, files, feedback and rewards | One function |
| `LocalAi.swift` | macOS and iOS, 309 lines each, the same byte for byte | One shared file, today |
| "May this chat be read for a summary" | Five | The day leaves out muted and snoozed chats (`tldr.dart:300`, `:878`); the week does not (`tldr_week.dart:481-488`). The day's rule quotes a request for it |
| Signing in with PKCE; `PacedTimer` | MCP pictures, Google Chat, Discord; `app_seen.dart:83`, `office_runtime.dart:25` | One of each |

Not copies, though they look it: scam signs and Spam rules; the readers of times in topics and in actions; and the lines given to a model by the day, the week and the chat map, where making them one would change ids that devices share.

## Can go today

Checked by search in the working tree. None of it needs Rust.

| What | Lines | Why it is safe |
| --- | ---: | --- |
| Resource packs: `lib/packs` whole, and `ResourcePackHubScreen` (`lib/ui/look/resource_packs_ui.dart:50-162`) | 593 + 113 | `Look.pictures` is always false (`looks.dart:86`) and only tests open the screen. One way back is left: `packOf` (`pack_paint.dart:16`) asks the stylesheet instead, so a person's own CSS with `--app-chrome-sprites: pack` can still draw a pack kept from before. Decide it together with the Dial-Up drawing below. Keep `texturesSection` in that file, and `packOf` in `lib/market/listing_plugin.dart:110`, which is another function. About 110 lines of branches in six other files go too (`accent.dart`, `settings_appearance.dart`, `profile_bubble.dart` and three in `lib/ui/dialup`), and the read of a kept pack at start (`main.dart:284`, `desktop/main.dart:445`) |
| Naming a topic by a model: `LocalAi.topic`, `_topicFromSummary`, `Qwen.topic`, `topicFromSummary`, `ChatTopics.tidy`, `sameTopic`, and `topic` in both `LocalAi.swift` | about 94 Dart, 68 Swift | Called only by tests |
| `automodStandIn` (`automod.dart:1439`) | 1 | One mention, in a comment. The relay's copy must change with it |
| `RevokedRecords` (`market_models.dart:367-391`) | 25 | The two getters used elsewhere belong to `InstalledPlugins` |
| `Ed25519.verify` (`curve25519.dart:177-191`), `ofCaip`, `erc20Approve`, `coinsOf`, `StardustCalls.isUsed`, `StardustCalls.statusOf`, `StardustCalls.isUsedCall` (`stardust_voucher.dart:306-319`) | about 30 | Tests only |
| `ClaudeBrowser.tabMembers`, `ClaudeDm.readyHere`, `PluginRegistry.shippedSectionIds`, `DashboardFilter.messages`, `TldrLayout.remove`, `PluginSyncList.seal` and `open` | about 20 | No caller, or tests only |
| `signDigest`'s own signing (`eth_tx.dart:103-126`) | about 15 | `AccountCrypto.signHash` does it |
| `Look.rounding`, `Look.font`, `Look.ready`, `AppState.textScale` | about 10 | Constants: null, null, true and 1.0 |

The Dial-Up drawing (`lib/ui/dialup`, 999 lines) is not quite dead: `VoiceFace` and `voiceCorner` are used in calls and circles, and a person's own CSS can still switch the look on through `--app-chrome-style`. That is a decision.

## In a browser

The core is there already, as WebAssembly: short calls run in the page, long ones in a worker. No Dart twin has to stay for its sake. Today automod, the day and topics run on the page's only thread, so units 2 and 9 help there most. Unit 1 does not: Codes, Kinds and Spam are plugins, and the page starts with none (`lib/web/app.dart:234`). There is no model and no summary sync. The assistant's chat shows and syncs but runs no tasks. There are no packs, plugin sync, app lock, vault, wallet, chain reads or MCP pictures. Stardust, feedback and usage use the page's own HTTP, which the core must ask the host for. Link previews are a plugin too, so none are drawn in a browser. If they are ever switched on there, `HttpClient` from `dart:io` (`embeds.dart:328`) has to go first. That is read from the code, not tried.

## How it would be tested

| Table or test | Holds |
| --- | --- |
| `test/automod_vectors.json` | 218 messages, 62 names, 6 texts, 7 signed records; the same file the SDK's four languages use |
| `test/code_vectors.json` | 27 texts for sign-in codes |
| `test/notify_hush_vectors.json` | 3 scenarios read by both Dart and Kotlin |
| `test/vectors/argon2id.json`, `name_chain_v1.json` | the PIN's hash, names on the chain |
| `test/wallet`, `test/stardust` | RFC tables, transactions made by Foundry |
| `test/claude/claude_dm_test.dart` (1,499 lines) | tasks across several devices, with a made-up clock and transport |
| `test/core/core_test.dart`, `test/topics/topic_sections_test.dart`, `test/tldr/week_batches_test.dart` | the calls already moved |

Tables to make first, written out by today's Dart and then read by Rust: every kind and spam rule with a text that meets it and one that nearly does; actions and dates with a fixed "now"; one summary input of each kind with its id; canonical JSON and phrases from the kit; agent certificates with odd names; a payment card and a tip as sent. Tests that swap a singleton, read a static counter or hand over a Dart closure as a rule have to be written again.

Before the ranking is trusted, time five things in a release build on a real account: the first sorting after a start, one build of the list, the TL;DR count, automod over 1,000 messages with the first decode of its word list, and one paid post in and out.

## Not looked at

- WalletConnect's client and relay (887 lines) and the theme codes (about 340) were read by one reader only, so their shares are rough.
- Nothing was run on a phone. Every time here is from a Mac.
- Whether the SDK's Rust automod builds for a browser once split, and whether the relay can load a library where it runs. Neither was tried.
- `lib/gm`, `lib/dev`, `lib/art` and most of `lib/kit`: counted and skimmed.
- Packs other people have made: none were timed.
