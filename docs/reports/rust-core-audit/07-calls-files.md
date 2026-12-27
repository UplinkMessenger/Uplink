# Calls, sound, pictures and files

This part is calls between people, everything recorded, played or changed as sound, music shared in a call, and files: the shared Files spaces, a chat's attachments, folder sync and Drop. It is 26,558 lines of Dart (`wc -l`, 25 December 2026): calls 6,678, sound and recording 8,687, files 11,193. About 17,000 of them could leave Dart, an estimate added up file by file. The most useful thing to know is that **the heavy arithmetic has already moved**. Sealing, hashing, mixing, waveforms and thumbnails are calls into `native/core` today, and the sound of an ordinary call does not pass through Dart (a whisper's does, every 40 ms, and so do the ElevenLabs voice changer's and lossless music's). What is left is mostly rules, state and waiting, worth moving so that there is one copy and another UI can have it. Much of the slowness that remains is in how the work is arranged, and several cures need no Rust.

The counts leave out the screens (`lib/ui/calls`, `lib/files/ui`) and the files of `lib/voice` about spaces and chat, such as `hangout.dart`.

## The units at a glance

"Goes" is the number of lines that would leave Dart, as the readers judged it.

| # | Unit | Comes from | Goes | Size | Main reason |
|---:|---|---|---:|---|---|
| 1 | Call names and packets | `lib/voice/voice.dart`, `packages/uplink_voice/lib/media.dart` | 420 | M | One copy |
| 2 | Files list | `files_model`, `kept_log`, `file_kinds`, `media_inside`, `drive`, `received_file` | 1,600 | L | Another UI |
| 3 | Files client and deal links | `files_api`, `files_http`, `files_http_io`, `deal_link` | 640 | M | Speed, one copy |
| 4 | Transfer engine | `files_store`, `chat_uploads`, `local_thumbs` | 2,200 | XL | Speed |
| 5 | Streaming and disk cache | `file_stream`, `disk_cache`, `file_cache_manager` | 1,300 | M | Another UI |
| 6 | Folder sync | `folder_sync` | 1,300 | L | Another UI |
| 7 | Drop packets and inbox | `lib/drop/wire.dart`, part of `host.dart` | 520 | S | Another UI |
| 8 | MP4 merge and names | `mp4_merge`, `mp4_names` | 580 | M | Another UI |
| 9 | Music queue and deck | `spotify_queue`, `spotify_deck`, `spotify_lookup` | 757 | M | Another UI |
| 10 | Ringing and other devices | `friend_calls`, `remote_call`, part of `channels` | 730 | M | Another UI |
| 11 | Call session and whispers | `voice`, `whispers`, `whisper_packets`, `call_wait` | 1,540 | XL | Another UI |
| 12 | Side links and shared music | `screen_sound`, `spotify*`, `flac` | 2,200 | L | One copy |
| 13 | Take, mixer and track writer | `recorder`, `recording_playback`, `recording` | 1,530 | L | Speed, one copy |
| 14 | Words, soundboard, voice changer | `scribe`, `captions`, `soundboard`, `watch_together`, the changers | 1,644 | M | Another UI |

Two things have to exist elsewhere in the core first. One is **events**: the core answers questions but does not yet speak first, and transfers, rings and a call all need it to. The other is **circle keys, rosters and roles, and one way out to the relay**, which units 2 to 6 and 11 lean on.

Some of this is finished: `native/core/src/files.rs` reads, seals and hashes a piece in one call (`lib/files/files_store.dart:1279`, `:1823`), `recording.rs` mixes voices and draws waveforms (`lib/voice/recorder.dart:587`, `lib/voice/recording_playback.dart:203`, `:359`), and `pictures/thumbnail.rs` makes thumbnails. The core is now built for iPhone and Linux as well, so their Dart versions are gone.

## What costs time today

Worst first. "Counted" means worked out from the code, "reasoned" means nobody has timed it.

| Path | Where it runs, how often | Cost | How known |
|---|---|---|---|
| The recording lane is added up again from the start inside `build` (`lib/ui/calls/recording_float.dart:412`) | UI thread, every move of a fader, mute or solo | 36,000 steps a voice for an hour; while recording, each step walks that voice's fader changes (`packages/uplink_voice/lib/recording.dart:426`) | Reasoned |
| One queue for every upload (`_pump`, `files_store.dart:1111`) | Waiting, always | A photo for a chat waits behind a film going to a Files space | Read in the code |
| The whole file is hashed before its first byte goes (`files_store.dart:1186`), read again to seal, and a third time when picked up part way (`:1238`) | Core's threads, every upload | 16 MiB in 14.8 ms (test runner, PR 2077), so seconds for a film, plus the disk | Measured, scaled |
| Signatures for the Files service (`lib/files/files_api.dart:85`, `files_store.dart:811`) | UI thread where the key is in Dart; one a 4 MB piece, five a small file | 2.5 ms each in Dart, 0.03 ms in Rust | Measured, compiled, quiet Mac |
| Small files go one after another, five round trips each | Waiting, every upload | 485 ms a file on a made-up 70 ms line, the best of four runs (5,814, 5,817, 6,460 and 13,102 ms for 12 files) | Measured, test runner |
| Meters while recording (`recorder.dart:410`) | Every 50 ms: the loops over the samples on the UI thread, the file calls asynchronous | About 96,000 samples and 80 file calls a second for each voice | Counted |
| Meters while playing (`levelAt`, `recording_playback.dart:500`) | UI thread, every 40 ms | Three blocking file calls a voice; four voices make 300 a second | Counted |
| Every kept recording's words are read and parsed as the list is drawn (`lib/ui/calls/recording_ui.dart:383`, `lib/voice/scribe.dart:133`) | UI thread, every rebuild | Grows with the transcripts | Reasoned |
| `queue.json` is written whole, three times a file (`files_store.dart:668`) | UI thread, every upload | 1,000 files dropped at once: about 3,000 writes of up to 500 KB | Reasoned |
| The first look at a large Files space decodes its kept list (`files_store.dart:2075`) | UI thread, once a space a run | Up to about 12.5 MB of JSON | Counted |
| Downloads joined (`files_store.dart:1796`) and the player's local server (`lib/files/file_stream.dart:663`) | UI thread, every download and streamed film | Every byte passes through | Not timed |
| Alone in a call, the meter is two WebRTC connections to oneself (`packages/uplink_voice/lib/rtc.dart:536`) | WebRTC, while on the screen | Being alone takes 7 to 11% of an emulator core in all, 0.03% put away (`docs/reports/performance-audit.md:194`); the meter's share is not known apart | Measured |
| At every arrival, mutes and volumes said again for everyone (`lib/voice/channels.dart:1431`) and every sender retuned (`rtc.dart:1602`) | Platform messages; the main thread on a Mac | About 1,500 a device while ten people join | Reasoned |
| Lossless music turned to FLAC (`packages/uplink_voice/lib/flac.dart`) | UI thread, 25 times a second | 96,000 samples a second, only for those who asked for it | Not timed |

### Where speed is a reason to move something

Signatures are the clearest: about 12.5 ms of the UI thread for a small file (five signatures at 2.5 ms), against 0.15 ms in Rust. Over 200 photos that is two and a half seconds. Meters are next, being steady and worse with each voice. Downloads and the player's server are a likely third, to be timed first.

### Where it is not

- **A call's own sound.** Capture, Opus, mixing and playback are native.
- **Sealing on a good line.** Sealing and hashing a 4 MiB piece went from 26.7 to 10.9 ms on a Mac when the hash joined it (PR 2089), and 128 MB went to a relay on the same Mac in 1,011 ms. After both of those, commit `dd5aa4c54` had Rust clear the scratch memory, and a piece went from 12.3 to 3.8 ms. On an Android emulator the piece fell from 32.0 to 12.7 ms while the 128 MB upload stayed at 11 seconds. What limits it there is not known. The newer call, which also reads the piece, is untimed.
- **Mixing.** Four voices of 30 seconds take 3.13 ms, from 15.08 ms (PR 2083).
- **A call's packets.** At the 100 MB/s that Dart's AES reaches in a compiled run on a quiet Mac, a busy join is about 50 ms of it. That is reasoned; no phone has been measured.
- **MP4 boxes, the music queue, the folder plan.** All small. A quiet folder pass over 2,000 files takes 5.4 to 7.7 ms.

### Cures that need no Rust

1. Keep one place per voice in the recording lane and step it forward.
2. Give chat attachments a second upload lane.
3. Put "has words" in the recordings' index, so a list never opens a transcript.
4. In `_enforce`, send a mute or volume only where it differs from what was last sent for that track.
5. Hash while sealing and keep each piece's hash, so a file is read once and a pick-up checks piece by piece. The whole hash goes in the list entry, which is written last anyway.
6. Write the upload queue at most once a second, and when the app is put away. What a pick-up needs (the file's key, its blob and, with cure 5, each piece's hash) must still be on the disk before the bytes it is for are sent, as the key and blob are today (`files_store.dart:1215`, `:1231`).
7. Let a small file's requests overlap. Folder sync paces its own writes at 330 ms a file (`lib/files/folder_sync.dart:880`), so a long first sync can gain at most about 1.5 times.

## What moves into the core

The order is by dependency and risk, with what lies closest to the sound engine last. In every unit the core gets its clock and random bytes from the host, so that a test can give them.

### 1. Call names and packets

Names and keys from a space's seed, its JSON and link, the words of a call, Opus settings, picture size, choice of sound device. All pure.

- **Calls:** `space_names(seed, admins_only_by?)`, `space_link`, `space_of_link`, `call_packet_write`, `call_packet_read`, `best_opus`, `video_for(others)`, `device_choice`.
- **Start from** the SDK's Rust, `core/src/space.rs`, and its `vectors/core.json`. It lacks the admins-only call room and the seeds of a group's and a friend's call.
- **Must stay:** the derivation labels; the link form `#seed.name.owner.kind`, with a relay's host after `@`; an unknown kind of space read as voice (`voice.dart:35`); the packet kinds `me offer answer ice moved wh wt sb mu ss os osg cap`.

### 2. Files list

From log entries to files and folders: what an entry may do, who is believed, which names are allowed, and what is inside a media file.

- **Calls:** `files_open`, `files_apply(entries, rosters)`, `files_view(folder, sort, search)` a page at a time, `files_kind`, `media_inside`. **Event:** `space_changed`.
- **Needs:** a folder for the kept list, and signing where the key stays in a platform keystore; from elsewhere, roles and rosters, circle keys and the kept-file writer (`lib/inbox/kept_writer.dart`).
- **Must stay:** the signed words, `ghost-files op v2|` and then JSON exactly as Dart's `jsonEncode` writes it, keys in UTF-16 order (`lib/files/files_model.dart:459`, `:521`). A roster entry goes in first, a gap in the log is an error, and reading stops before an entry whose circle key has not arrived. Names are cut at 200 and folders at 80 **UTF-16 units**, which can split an emoji. A Rust string cannot hold half of one, so put it in the vectors first. The kept list stays at `space-files/spaces/<room>.json` with its `.tail`.
- **Mind:** `SpaceFile` is named in about 26 files outside `lib/files`; the generated type should keep its fields.

### 3. Files client and deal links

Requests, signatures, answers and errors, and a shared deal's manifest.

- **Calls:** `files_request(space, op)`, `deal_open(link)`. A refusal has to carry the current offset or place, because a pick-up depends on it.
- **Needs:** one HTTP way out that follows the app's route, direct or by the hop, Tor or the VPN (`lib/net/tunnel/tunnel.dart`). This unit waits for that one.
- **Must stay:** the signed words, `ghost-files v1`, method, path, time and hash on lines of their own; and the time allowed for an answer, 45 s and one more for each 16 KB sent.

### 4. Transfer engine

Uploads, downloads, chat attachments, pick-up after a restart, and the entry in the list.

- **Commands:** `upload`, `upload_for_chat`, `fetch`, `cancel`, `retry`, `remove_unfinished`, `open_space`, `close_space`, `append`. **Query:** `transfers`. **Event:** `transfer_changed`, at most eight a second and apart from `space_changed`, so a moving bar never redraws a list.
- **Needs:** paths the person picked, whether a call is on (two ways at once, not four), signing.
- **Must stay:** 256 KB chunks under AES-256-GCM, with a file's own chunk size taken from 4 KB to 4 MB; the nonce and additional data as in `packages/uplink_crypto/lib/file_seal.dart`; list entries one at a time, read and signed again after a clash, up to 16 times; the fields of `queue.json`, which older builds read.
- **At the same time:** cures 2, 5 and 6; waiting when the relay says to slow down, where today that stops the upload until the person presses Try again (`files_store.dart:1387`); codes in place of the English sentences compared today.

### 5. Streaming and disk cache

A film plays while it comes down, through a small server on this device.

- **Commands:** `stream_open` giving an address, `stream_whole`, `stream_close`, `cache_trim`, `cache_clear`. **Query:** `stream_held` for the scrubber (`lib/ui/calls/video_screen.dart:559`). **Event:** `stream_moved`.
- **Must stay:** data on disk before the index that names it; after a seek one chunk, then up to four; partial films kept to 1 GB and 14 days; nothing trimmed while it plays.

### 6. Folder sync

One computer folder kept the same as My files.

- **Commands:** `sync_choose`, `sync_stop`, `sync_resolve_held`. **Event:** `sync_state`.
- **Must stay:** a removal of more than 20 files, or of more than 3 where that is over half, is held until the person answers; what is removed goes to `.ghost-deleted`; the journal's form.
- **At the same time:** a new file is brought to the cache and then copied (`folder_sync.dart:528`), so it is written and hashed twice.

### 7. Drop packets and inbox

What two nearby devices say, and what has arrived. **Calls:** `drop_packet_read`, `drop_packet_write`, `drop_inbox`. The rest of `lib/drop/host.dart` asks at each step whether the app is locked and the friend verified, and that asking stays exactly where it is in the order.

### 8. MP4 merge and names

About 300 lines of Rust. **Calls:** `mp4_finish`, which must say whether the picture went in, and `mp4_tracks`. **Must stay:** the first track is called `Everyone` in every language, because the player finds it by that word (`recording_playback.dart:52`); the picture is last; only the first sound track is on; the BT.709 mark on pictures from Windows.

### 9. Music queue and deck

Who added which song and what plays next. **Calls:** `music_apply(state, ask, who, now)`, `music_next`, answering with codes, not sentences. **Must stay:** 100 songs and 20 a person, at most 56 KB said, titles cut by UTF-16 units but never through a pair.

### 10. Ringing and the account's other devices

A friend's call, a group's ring, an offered space and "you are in a call on your computer" are held by three classes. One machine should hold the list and say what is on top.

- **Commands:** `ring_friend`, `ring_group`, `answer`, `decline`, `dismiss`, `offer_space`, `remote_set`, `switch_here`. **Event:** `ring_changed`.
- **Mind:** a friend's call joins its room *before* it rings, and leaves if the ring could not be sent. That rule sits in a widget (`lib/ui/chat/thread.dart:203`), so a second UI would lack it.
- **Must stay:** 35 s for a friend, 30 s for a group; for other devices a beat every 20 s, believed for 55 s.

### 11. Call session and whispers

`VoiceSession` is 1,082 lines, 711 of them code. It becomes a machine with no clock, socket or WebRTC in it: what happened goes in, a list of things to do comes out. The seam is there already, `VoicePeer` and `VoiceMedia` (`media.dart:12-145`). Whispers are part of the same library and move with it.

- **In:** joined, left, packet, link up or lost, tick, microphone, camera, deafen, a new key, who is refused, listens only, is locked or may be reached directly, the app put away. **Out:** send, make or close a connection, take a description, play a sound, ask for a key, changed. Each media command needs a number, so that a late answer from WebRTC finds the connection it was for.
- `best_opus` runs between making a description and setting it (`rtc.dart:1802`, `:1815`), so it stays a call of its own.
- **Must stay:** the higher id's offer stands when two cross while the lower id mends first (`voice.dart:426`, `:1217`), with the allowance for builds 0.12.18 and 0.12.19; one person's packets acted on in order (`:1359`); of two devices of one account the later join stays; leaving while still coming in (`:824`, `:841`); nothing sealed under an older key of a circle than the newest known (`:504`); the rules on who agreed to be recorded.

### 12. Side links and shared music

A screen's sound and a DJ's music each run their own offer, answer and retries beside the call; about 130 lines are the same. One `side_link` machine can serve both, with the music session on top. The differences stay: music has one source and one ear, a shared screen has an ear for each sharer; music's request carries `ll`; lossless turns the order of relays round. FLAC and its player (about 870 lines) are only worth moving if the core can hand samples to the sound output without going back through Dart.

### 13. Take, mixer and track writer

- **Commands:** `take_begin`, `take_add`, `take_mix(fader, mute, solo)`, `take_end`, `opened_play`, `opened_seek`, `opened_save_mix`. **Event:** `levels`.
- **The gain comes from the writer.** The sound engine already sees every sample. If it hands up a peak **and** a power every 50 ms, both sample loops on the UI thread go. The 100 ms peaks kept today carry no power.
- **Must stay:** the keys of `recordings.json`, the WAV's 44-byte head, raw files deleted last, the mix byte for byte with its 480-sample ramp, meters closed before a file is mixed or deleted.

### 14. Words, soundboard, voice changer

Last, because each piece is small and waits on something else: the language model for words, a player for the soundboard and watching together, levels for the leveller. **Must stay:** `.srt` beside the MP4, where the player looks for it (`lib/ui/calls/video_engine.dart:186`), and silence, not the plain voice, when changing a voice fails.

## What stays in Flutter or with the system

| Stays | Why |
|---|---|
| WebRTC: connections, capture, codecs, rendering | It is `flutter_webrtc`'s on five systems and the page's own in a browser. A second UI brings its own behind the same seam |
| The sound engine: `native/voicefx`, DeepFilterNet, the rings, the track writers | It runs in WebRTC's 10 ms callback, which may not wait. It belongs beside the core, not behind its door |
| Screen and camera capture, permissions, Android's foreground service, ducking | Each system's own, and the order on Android is fixed |
| System decoders and video players | Opening a recording is mostly this: 146 ms before the Rust work, 136 ms after, on a Mac |
| Speech recognition, Spotify's own buttons, Discord's voice (Go) | The system's, or another app's |
| Pickers, share sheets, the street map, every screen | Display, and permissions given to a window |

## Said more than once

Side links are in unit 12.

| What | Copies | Differ? | Right one |
|---|---|---|---|
| `CallRecorder`, `Scribe`, `LiveCaptions`, `MusicSink` in Swift | `macos/Runner` and `ios/Runner`, 1,041 lines each | No. `tool/ci/mac_media.test.mjs` holds only two of the four equal | One shared folder |
| Track writer, about 170 lines | Swift twice, Kotlin, C++ | Windows writes zeros into a gap, the others lengthen the file | One, in the sound engine |
| Music ring and feed | Swift, C++, Kotlin | 40 and 200 ms on a Mac, 100 and 300 ms on Windows | Not settled; may be deliberate |
| Highest Opus | The peer (`rtc.dart:1802`), again the session (`voice.dart:1290`, `:1443`) | Yes, once the quality is changed during a call: the session keeps what it joined with (`voice.dart:468`), the peer reads the new setting (`rtc.dart:1228`) | To be settled; the comment at `rtc.dart:1224` says such a change waits for the next call |
| Call packets and names | App, SDK's Rust, SDK's TypeScript | The SDK's lacks what unit 1 lists | The app's, as vectors |
| 16-bit WAV heads | `live_changer.dart:212`, `lib/desktop/linux_voice.dart:95`, the core | No | The core's |
| Reading a range of a file from the relay | Three in `lib/files` | In when they give up, and whether they go on from where they were | One that does both |
| Signing a Files request | `files_api.dart`, `deal_link.dart:209`, `lib/net/relay_rewards.dart:98` | Not in the signed words. `files_api.dart:95` also sends a piece's hash and length as headers, and `relay_rewards.dart:101` makes each time later than the last | One that keeps both |
| Clearing old streams | `file_stream.dart:915`, `disk_cache.dart` | The cache's leaves alone what is in use | The cache's |

## Can go today

None needs Rust. Each was checked for callers in the app, its packages and its tests.

| What | Lines | Why it is safe |
|---|---:|---|
| The second copies of the four Swift files above, into one shared folder | 1,041 | Byte for byte the same (`cmp`) |
| `RecordingMeter.read` and `_fileOf` (`recording.dart:117`, `:248`) | 52 | The app calls `readAsync` only; five test files move to it |
| `mixPcm` (`recording.dart:526`) | 64 | The core mixes; only tests call it, some to compare against, which can become a fixture |
| `FileStream.evict` and its helpers (`file_stream.dart:915`) | 45 | The app always gives `trimPartials` (`files_store.dart:1633`). One test calls it, and every stream the tests make falls back to it (`file_stream.dart:224`), so that line changes with it |
| `SpotifyApp.seek`, with its Swift and C++ | 12 | Nothing calls it; a stand-in in tests implements it |
| `queued` in `VoiceFx.swift`, `VoiceFx.kt`, `voice_fx.cpp` | 7 | Dart never sends it. `voicefx_queued_ms` stays, since `feed` answers with it |
| `level` in `ScreenSound.swift:43`, `vfx_stretch_latency`, `anySolo`, `FilesApi.put` | 7 | No caller in the app; `put` has one in a test and one in a tool |

`RtcMedia.defaultIce` is empty on purpose, and a test keeps it so. Comments that say a browser has no calls are out of date since 25 November 2026 (`lib/web/app.dart:125`).

## In a browser

- **Calls** work, with the page's own WebRTC and all the Dart on the page's one thread. There is no recording, voice changer, screen sharing or whispering.
- **Music** can be heard and asked for, not played to others.
- **Files** are picked, sent and fetched whole, sealed by the browser's own AES. There is no kept list, queue, cache, streaming or sync.

The core runs there as WebAssembly, on the page for quick calls and in a worker for the rest, so units 1, 2, 3, 9, 10 and 11 can have one copy. Three things follow.

1. No interface may assume a path. A file is a path, or a source read by range.
2. The browser's own AES should stay for whole files until WebAssembly has been timed against it.
3. When the core faults on the page, `native/core/dart/lib/src/door_web.dart` puts a fresh copy in its place. That is right only because quick calls keep nothing. A call session keeps a great deal, so it needs another home or an owner that can say the call was lost.

The sound engine cannot run in a browser, so there will be two media paths for good, parting at the seam in unit 11.

## How it would be tested

- **Calls:** `test/voice/voice_mixed_builds_test.dart` runs today's session against two older ones kept in `test/support/voice_builds` (1,942 lines). It works on packets, so a Rust session can take a seat in it: the best check there is for unit 11. Beside it are `voice_mend_test`, `voice_channels_test`, `friend_calls_test`, `remote_call_test` and `screen_sound_test`.
- **Sound:** `test/voice/mix_test.dart`, `flac_test.dart` with `test/support/music_chunks.bin`, the package's `mp4_merge_test`, `native/voicefx/test`, and the tests in `recording.rs`.
- **Files:** `test/files` and `test/drop` hold 16,539 lines. Those that run a real relay can take a Rust engine as they are; those with a stand-in for `FilesHttp` have to be rewritten.

**Vectors are missing**, and are each unit's first job. There are shared ones for circles' seals, automod and rosters (`test/*_vectors.json`, `test/vectors`), but none in the app for Files entries, name cleaning, who is believed, call links, `me` packets or whisper packets. Write them from today's Dart *before* the Rust, and have both read them.

`tool/perf/core_bench.dart` times every kind of core call. Four measurements would settle the most: the meters on a mid-range Android phone, a download and a streamed film on the UI thread, the recording lane at one hour, and the emulator's 11 seconds.

## Not looked at

- Nothing was built or run for this chapter. Every time in it is an earlier measurement, none from a real phone or from Windows.
- `channels.dart` and `spotify.dart` were read in part, `hangout.dart` only where calls use it.
- Not read: `rnnoise`, the stretch library, DeepFilterNet, `call_video.cpp`, `music_sink.cpp` and `flutter_webrtc`.
- The Go side of Discord's calls (3,354 lines) was searched, not read. Most tests were read by name only.
- "Goes" is a judgement of each file. Expect it to be out by a tenth or more either way.
