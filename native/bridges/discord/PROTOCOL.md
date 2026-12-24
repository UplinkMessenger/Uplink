# Uplink's Discord helper: the protocol

The protocol is the one all of Uplink's account helpers share: [../ACCOUNT_HELPERS.md](../ACCOUNT_HELPERS.md).
This file says only what is Discord's own.

Run: `discord-sidecar --dir <folder>`. The folder holds `session.json` and `servers_off.json` (mode 0600),
`discord.log` and `avatars/`. The log names operations, ids and numbers, never what was written. It is emptied as the person signs
out, and kept where Discord ends the session: it is then all there is to say what went before.

## Signing in with a code

The code Discord's phone app scans, as Discord's own login page shows one. The session is made by the helper for itself,
by one client from the first request to the last, and used by that client from then on: Discord ends a session made under
one browser's name and used under another.

- `link` `{"try"}` → `null` at once; a new one takes the place of any under way. `link_cancel` → `null`: stops it, and nothing more is
  said of it. Where Discord is making the session at that moment, it is signed out again as it arrives. Once it has arrived the
  sign-in finishes.
- Events, in this order, each at most once, with the `try` (a number of the app's own) of the `link` they come of, so that the
  end of one is not taken for the next one's:
  - `qr` `{"url", "timeout"}`: the text to draw as a QR code, and the seconds it lasts (about five minutes).
  - `link_scanned` `{"name"}`: the username of the account the phone is signed in to, to show before it is approved.
  - `link_agreed`: approved on the phone; Discord is asked for the session.
  - `link_check` `{"url"}`: Discord wants a check that a person is there (hCaptcha), as it often does. `url` is a page the helper
    serves to this computer alone, to be opened in the person's own browser; its answer comes back by itself. It waits five
    minutes. The helper never answers a check, and takes part in one only: a second ends the sign-in.
  - `linked` and `connected`, as for any sign-in, or `link_failed` `{"error", "again"}`: `again` false where another try soon
    would only make Discord warier. After `link_agreed` that is every answer of Discord's: only a check left undone, or Discord
    out of reach, may be tried again at once.
- `session.json` says `"own": true` of such a session, and when it was `made`. One Discord ends within the hour is said to be left
  alone for a few hours, not to be signed in to again. It stays on this device: the app copies it to no other. `unlink` signs it
  out at Discord (POST /auth/logout, eight seconds at most) before it is forgotten.

## Signing in with a browser's token

`sign_in`'s `cookies` must carry `token`: the account's token, from discord.com in a browser signed in to the
account, with or without the quotes the browser's storage shows round it. Real cookies beside it are taken and not
used. The helper connects to Discord's gateway with it; Discord's answer (READY) says whose it is. A missing token,
a bot's token (`Bot …`) or one Discord refuses is an error saying so. `session.json` keeps the token, who it is, and
the "heartbeat session" Discord's website keeps between runs. It keeps the `build` of Discord's app the session last said it
was, too, so that the first requests of the next run name the same client as its connection. `who` and `history` wait for that
connection's READY, twenty seconds at most.

## Servers

Each server is a workspace, as Slack's helper gives its workspaces (../slack/PROTOCOL.md, Workspaces), so the app lays
both out alike. One token is every server: there is no signing in to one.

- `workspaces` → `[{"id", "name", "domain", "url", "icon", "me", "my_name", "handle", "connected", "muted",
  "muted_until"}]`: every server the
  person is in, in their own order (READY's `user_settings.guild_positions`, the rest after in READY's order). `domain`
  is always empty; `url` is `https://discord.com/channels/<id>`; `icon` the server's picture as a file under
  `avatars/`, null until fetched (fetched beside the answer, then a `workspaces` event); `my_name` the person's nickname
  there, else their name. `muted` is the server muted as a whole in Discord, `muted_until` when that mute ends
  (milliseconds since 1970; 0 for as long as it is left so). An error until Discord has said which servers there are, in this
  run: an empty list means that there are none.
- `status` carries `workspaces` too, as the op gives it; left out until then. `own` is true in it, in sign-in's answer and in
  the `linked` event where the session was made with a code, for this device alone; else it is left out.
- `channels` with `team` (a server's id; the first server without one) → `[{"id", "name", "topic", "purpose",
  "private", "archived", "member", "members", "unread", "mentions", "last", "category", "category_id",
  "category_position", "position", "can_send", "slowmode", "nsfw", "announce", "muted", "muted_until"}]`: its text and
  announcement
  channels the person may see (worked out from READY's roles and the channel's overwrites; shown where that can't be
  worked out), in Discord's order: those in no category first (`category_position` -1), then each category by its
  `category_position`, a category's channels by `position`. `private` is a channel closed to the server's @everyone;
  `member` is always true (Discord has no channels to join) and `all` gives the same list; `purpose`, `archived`
  and `members` are never said. `unread` is 1 where something is new, `mentions` Discord's count of mentions unread.
  `can_send` is whether the person may write there, `slowmode` the seconds between one person's messages, `announce`
  an announcement channel, `muted` the channel, its category, a thread's channel or the server muted in Discord now
  (a mute for a while that has run out is none), `muted_until` when it ends (0 for as long as it is left so; with
  several mutes in force, the last to end).
- A server channel's `chat` event carries `team`, `kind` (`channel`, or `private` as above), `name` (without #),
  `topic`, `category`, `category_id`, `category_position`, `position`, `can_send`, `slowmode`, `nsfw`, `announce`,
  `muted`, `muted_until` and `mentions`, as `channels` says them. A direct message's or group's carries `muted`
  and `muted_until` too, as Discord's settings for direct messages say.
- `muted` (event, with `team`, or none for every server): what is muted changed, in Discord while the helper runs
  (USER_GUILD_SETTINGS_UPDATE) or as a mute for a while ran out. The chats of it the app knows are said again first;
  ask `workspaces` and the server's `channels` again.
- `unlink` with `team` is refused: a server is left in Discord itself.
- `servers_off` with `teams` (server ids) → null: the servers the person left out of Uplink, in place of those said
  before (none: every server in). Nothing of them is passed on from then (no `chat`, `message` or other event, not
  even a message for the person) and they are not subscribed to; `workspaces` still lists them, so they can be
  brought back in, and one brought back is subscribed to again. Kept beside the session, so a
  later start leaves them out from before it connects. The app says them again after each `connected`: a new
  sign-in starts with every server in.
- `workspaces` (event): the servers changed (one joined, left or renamed, or icons fetched): ask `workspaces` again.
- `edit` with `to`, `target` and `text`: the person's own message's words, 2000 characters at most, not none.
- Threads: `channels` lists a server's active threads (including locked ones) the person may see, each right after its
  channel, with `thread` true, `parent` (its channel's chat id) and `parent_name`; a forum's posts are threads, listed
  in the forum's place (the forum itself holds no messages and is left out). A thread's `chat` event carries the same
  three. Writing requires Send Messages in Threads. For locked threads Uplink also checks Manage Threads.
- `channel_members` with `to` and `cursor` → `{"members": [person], "next"}`: the people this run has met in the
  server who may see the channel, by name, 100 a page (`next` the cursor of the next page, "" at the end). A person is
  `{"id", "name", "handle", "avatar", "title", "status_text", "status_emoji", "tz", "presence", "bot", "admin",
  "owner", "email", "phone"}`: `title` their highest shown-apart role, `admin` a role with Administrator, `owner` the
  server's owner; `presence` `active` (online, do not disturb) or `away` (idle, offline), "" where Discord has not
  said; `tz`, `email` and `phone` are never said. Discord gives no one's session a whole server's members (the
  website's side panel is filled range by range): those met are READY's, those of messages, and those a search found.
- `people` with `team` and `query` → `[person]`, 50 at most: those met whose name or username has the query in it. A
  query is first asked of Discord's member search (gateway op 8, as the website's @-box does), waiting two seconds at
  most for its answer.
- `contacts` with `teams` and a nonempty `query` → up to 50 people with matching names or handles, sorted by name.
  This searches the local member cache across the specified synced servers. It skips bots and the account itself,
  returns each user once and makes no gateway requests.
- `profile` with `team` and `who` → person, with their custom status.
- `presence` with `who` (a list of ids) → `{id: presence}`; `presence` (event) `{"id", "presence"}` when Discord says
  someone's changed.
- `open` with `who` → the direct message with them, as a `chat` (made where there is none; nothing is sent). It is the
  account's, of no server. An error for someone who is neither a friend nor in a chat with the person already: accounts that
  begin chats with strangers from another app than Discord's are the ones it limits.
- `typing` with `to`: the person is typing. `typing` (event) `{"chat", "from"}`: someone else is, in a chat the helper
  passes on.
- `pins` with `to` → `{"messages": [message]}`; `pin` with `to`, `target` and `remove`.
- `topic` with `to` and `text`: a channel's topic, 1024 characters at most.
- `create_channel` with `team`, `name` and `private` → the new channel's `chat`: a text channel, its name as Discord
  keeps one (`Book Swap` → `book-swap`); a private one is closed to @everyone and open to the person.
- `search` with `team` and `query` → `{"messages": [message]}`: Discord's own search of the server, newest first,
  each message with its `chat`.
- `emoji` with `team` → `[{"name", "url", "alias"}]`: the server's own emoji, by name (`alias` always empty).
- Discord refuses, in its own words, what the person may not do (pin, topic, a new channel without Manage Channels).

### What a message carries

- Discord's markup the app draws as written (bold, italics, strikes, code, quotes, spoilers, `[words](link)`) is
  passed on; mentions of people, channels and roles become `@name`, `#channel`, `@role`; a server's own emoji
  `:name:`; a time written for each reader's clock (`<t:…>`) a date in UTC; a heading a bold line; small print
  (`-#`) plain words; a command's mention `/name`.
- `cards`: a bot's embeds and a link's preview as cards, as Slack's helper gives an app's attachments (`color`,
  `author`, `title`, `link`, `text`, `fields`, `footer`, `ts`); a picture's or a video's preview alone is passed over.
  A poll is a card too: its question, each answer's votes, when it ends. `cards` (event) `{"chat", "target",
  "cards"}` when a message's change brings them (a link's preview arriving, a poll's votes).

Showing a server (`channels`, or `history` of one of its channels) subscribes to its live events as the website does;
each server is also subscribed to as the gateway connects, two seconds apart.

## Voice

The person joins a server's voice channel as themselves, as Discord's own desktop app does: no bot. One call at a
time; joining another leaves the first.

- `voice_channels` with `team` → `[{"id", "name", "category", "category_id", "category_position", "position",
  "stage", "can_connect", "can_speak", "limit", "bitrate", "people"}]`: the server's voice and stage channels the
  person may see, ordered as `channels` orders text channels. `limit` is how many may be in it (0 for any), `bitrate`
  the channel's in bits a second. `people` are `[{"id", "name", "avatar", "muted", "deafened", "video",
  "streaming", "speaking"}]`; `muted` and `deafened` are either their own or the server's.
- `voice_join` with `team` and `channel` → `{"people", "dave", "video", "can_video"}`: in the channel once Discord's voice server has
  taken the person; `dave` is the end-to-end encryption's version (1 where Discord uses it, 0 where not, as in a
  stage channel). Refused for a channel that is not a voice channel, one the person may not connect to, or one that
  is full. `video` reports VP8 negotiation and `can_video` reports permission and readiness to publish.
- `voice_video` with `channel`, `video` and `screen` sets the camera and screen flags. Screen takes priority
  on the single VP8 track. Sending both false stops transmission. The helper rechecks permission on each start.
  This shares the screen on the camera tile. A separate Go Live stream and system audio are unsupported.
- `voice_leave`; `voice_mute` with `mute` and `deaf`.
- Audio and video go over WebRTC between the app and the helper on this computer. The helper offers loopback
  addresses. On Windows, where the app can omit loopback, it also offers this PC's own IPv4 addresses and
  accepts only local addresses for the other end. The descriptions and candidates stay on the app's private
  pipes to the helper. There is one connection per person, keyed by `who` (their user id). `voice_offer` with `who` and `sdp` →
  `{"sdp"}` the helper's answer; `voice_connect` with `who` → `{"sdp"}` an offer from the helper, which the app
  answers with `voice_answer` (`who`, `sdp`); `voice_ice` with `who` and `candidate` (`{"candidate", "sdpMid",
  "sdpMLineIndex"}`). Wait for the helper's reply to `voice_offer` or `voice_answer` before sending `voice_ice`
  for that connection. Each connection's audio track brings that person's Opus as Discord sent it. The app's
  microphone, from whichever connection sends it first, goes to Discord as it was encoded. Nothing is decoded or
  encoded again in the helper. The helper's answer asks for Discord's bitrate and for silence to be left out
  (`maxaveragebitrate`, `usedtx`); packets of three bytes or less count as silence, and after 200 ms of it the
  helper says the person stopped speaking.
  The helper uses the video SSRC from Ready and announces video with op 12. It subscribes to one active
  layer per camera with op 15. It reassembles VP8 frames before DAVE encryption or decryption and
  packetizes them again on the other side. It discards incomplete frames.
- `voice_avatar` carries `id` and the local `avatar` path when a participant photo finishes downloading.
  `voice_video_state` reports `channel`, `video` and `can_video` on renegotiation. Stop capture if permission or VP8 is lost.
- Events: `voice_states` (`team`): someone came, went or changed in one of the server's voice channels, for
  `voice_channels` to be asked again. Who is in each channel is taken from VOICE_STATE_UPDATE and also
  from what Discord says a person's client in their place (voice_states.go): READY_SUPPLEMENTAL's `voice_states` at
  each connection (READY has none), and PASSIVE_UPDATE_V1 and V2 for a server not subscribed to, which is sent no
  VOICE_STATE_UPDATE. `voice_member` (`person`, and `gone` true when they left): in the call's own
  channel. `voice_speaking` (`who`, `speaking`). `voice_link` (`who`, `state`): a WebRTC connection's state.
  `voice_ended` (`team`, `channel`, `error`): the call ended other than by `voice_leave` (moved out, disconnected,
  the voice server lost), with words saying why.

How it reaches Discord: op 4 on the main gateway (with every field the website sends), then Discord's voice gateway
at version 8 (Identify, Select Protocol, heartbeats with the last sequence seen, resuming once it drops), its UDP
transport (IP discovery, `aead_aes256_gcm_rtpsize` or else `aead_xchacha20_poly1305_rtpsize`), and DAVE, Discord's
end-to-end encryption, through [dave-go](https://github.com/thomas-vilte/dave-go) (Apache-2.0) on
[mls-go](https://github.com/thomas-vilte/mls-go) (MIT); the WebRTC side is [pion](https://github.com/pion/webrtc)
(MIT). dave-go is a patched copy in `third_party/dave-go` (see its PATCHES.md). Discord's website itself uses WebRTC
to the voice server; the helper uses UDP, as Discord's desktop app does.

## The Discord cloner (clone.go)

Two read-only ops Uplink's Discord cloner (lib/discord_clone/) uses to copy a server the person is in into a new
circle. Neither changes anything on Discord.

- `clone_layout` with `team` (a server's id, needed) → `{"id", "name", "icon", "description", "owner", "roles",
  "channels"}`. `icon` is the server's picture's address on Discord's servers ("" for none), which `download` fetches
  as `{"url": …}`; `owner` its owner's user id.
  - `roles`: `[{"id", "name", "color", "position", "permissions", "hoist", "managed", "everyone"}]`, highest first.
    `color` is Discord's (0xRRGGBB; 0 for none); `permissions` Discord's bit field as a decimal string, as Discord
    writes it (bits as discord.com/developers/docs/topics/permissions lists them); `managed` a role Discord gives by
    itself (a bot's, a booster's, an integration's); `everyone` the server's @everyone (its id is the server's).
  - `channels`: `[{"id", "chat", "name", "type", "raw_type", "position", "parent", "topic", "nsfw", "overwrites",
    "visible", "private", "archived"}]`: categories first, then the channels, then the threads READY and the events
    since know of, each by `position`. `type` is `category`, `text`, `announce`, `forum`, `media`, `voice`, `stage`,
    `thread` or `other` (`raw_type` is Discord's number); `chat` the chat id `clone_messages` takes ("" for a
    category); `parent` a channel's category or a thread's channel; `overwrites` `[{"id", "type": "role"|"member",
    "allow", "deny"}]`, bit fields as decimal strings, an @everyone overwrite under the server's id; `visible` whether
    the person may see it (worked out as `channels` works it out); `private` closed to @everyone; `archived` a thread
    archived (only those Discord has said; archived threads are not asked for).
- `clone_messages` with `chat` (a server channel's or thread's chat id), optional `before` (a message id: where the
  last page ended), `before_ts` (ms: the range's end, used where `before` is none) and `after_ts` (ms: the range's
  start; 0 for none) → `{"messages": [<archived>], "more": bool, "next": "<message id>"}`: one page of up to 100,
  oldest first. Ask again with `next` as `before` while `more`. Discord's own notes (a pin, someone joined) are left
  out, as `history` leaves them. A direct message or a group is refused.
  - `<archived>` is `{"id", "ts", "author": {"id", "name", "handle", "avatar", "bot"}, "text", "edited", "reply_to",
    "reply", "attachments", "reactions", "pinned", "cards"}`: `text` as a `message`'s; `edited` when its words last
    changed (ms; left out for never); `reply_to` the id it answers and `reply` what Discord sent of that message (as a
    `message`'s `quote`); `attachments` its files and stickers as a `message`'s `media` (each `pointer` goes to
    `download`); `reactions` `[{"emoji", "count"}]`, every emoji with how many gave it (a server's own as `:name:`);
    `pinned` whether it is pinned in the channel. `avatar` is the picture's address, for `download`.
  - Each page waits 0.4 s before asking Discord, and the library waits out a 429 itself for as long as Discord's
    Retry-After says. While it does, a `clone_wait` event says so: `{"ev": "clone_wait", "seconds": <float>,
    "channel": "<channel id>"}` (`channel` where the request's address names one). A page that waits past the request's
    minute is answered with an error; ask for it again.

## Ids

All are Discord's own ids (numbers, as strings), passed back unchanged:

- a direct message or a group: its channel id, e.g. `1153138320998400000`.
- a server's channel: `guild:<server id>:<channel id>`. Only these have the `guild:` prefix.
- a message: its id. A person: their user id. `me` is the person's own user id, so it equals the `from` of their
  own messages.
- `handle` is the username (`name`, or `name#1234` for an account not moved to Discord's new usernames).
- `name` is the display name, or the username where there is none; in a server, the person's nickname there.

## Where Discord differs

- `chats`: the newest 20 direct messages and groups (READY's list, sorted by their last message). When the gateway
  connects, the newest 50 are said as `chat` events. Server channels are not listed: `channels` gives them (Servers).
  `snippet` is never given: Discord's list does not carry the last message.
- `chat`: `unread` is how many unread messages Discord counts for a direct message or a group; for a server channel
  1 means "something new" (Discord counts only mentions there). Where Discord has said nothing of a chat's read mark,
  `unread` is 0. A group's `avatar` is its icon, a server channel's the server's.
- `history`: pages of 50 by message id; `before_ts` is not needed and is ignored. `more` is true when the page was
  full. Discord's own notes in a channel (someone added, a call, a pin) are left out.
- `send`: at most 2000 characters. `quote` needs only `id`. Discord's live stream says your own sent message back as
  a `message` event with the same id and `mine` true.
- `send_media`: one file, attached as the website does (Discord gives an upload address, the file is put there, the
  message names it), with `text` as its words.
- `read`: marks the chat read up to `upto`; without it, up to its newest message.
- `react`: a unicode emoji (fully qualified on the way, so ❤ goes as ❤️), or a server's own as `name:id` or
  `<:name:id>`. `remove` takes back the person's own.
- `delete`: your own message (in a server, others' too where the account may manage messages), deleted for everyone.
- `message`: `media[].pointer` is `{"url", "chat", "message", "attachment"}`. Discord signs attachment addresses and
  they run out after about a day; `download` then asks Discord for the message again and fetches the fresh address.
  Mentions are written `@name`, a server's own emoji `:name:`. A forwarded message's words follow its own, quoted
  with `> `. `quote` is `{"id", "text", "from", "name"}` for a reply (`mime` in place of `text` where the message answered is a file with no words; the id alone where Discord sent nothing of it). `reactions` include `count`, `key` (Unicode or `name:id`) and `from` (own ID if selected, otherwise empty).
- `reactors`: `to`, `target`, `emoji` (the reaction key) returns up to 100 people as `[{"id", "name"}]` on hover.
- `edited`: said when a message's words change (not when Discord adds a link's preview). `deleted`: a message was
  deleted. `reaction`: anyone's, with a server's own emoji as `:name:`. `receipt`: only from the person themselves
  (they read the chat in Discord's own app), `kind` `read`.
- `unlinked`: Discord refused the token (the gateway closed with 4004, or a request answered 401).
- `who`: someone met in this run, else asked of Discord by id.
- `avatar`: files under `avatars/`, named by a hash of whose picture it is and which; Discord's picture addresses
  need no token.

## Not supported

Nothing in the shared protocol is refused outright. What is partial is listed in README.md under "Not yet"; an op
the helper does not know is answered with an error.

## Conversation controls

A linked status with `conversation_v2` supports `history.around`, strict reply
references and `entities`. Each entity has a UTF-16 `start` and `length` in
the displayed text, including the prefix. The `user` is a member ID,
`channel:<id>` or `role:<id>`. Only selected recipients can notify. A reply
can also set `notify_author`, which defaults to false. `mention_roles`
returns a map of mentionable role IDs to names for a team.

`thread_directory` returns visible threads and forums from the server state.
The `thread_sync` event lists
active child chats and the parent IDs covered by a sync. A missing or empty
parent list covers the server. `left` invalidates an individual child.

### In-app Discord threads

When sign-in, `linked` or `status` reports `thread_actions: true`, text and
announcement channels can advertise `can_start_thread`, `can_start_private_thread` and `can_browse_threads`.
Each request includes `actor` (signed-in user ID), `team` (guild ID) and `to`
(the parent chat ID, `guild:<guild>:<channel>`). IDs are strings.

- `start_message_thread` takes `target` (starter message ID) and `name`.
  `start_thread` takes just `name` in a text channel. Both create channel-visible
  threads. A separate `start_private_thread` takes `name` and requires Create
  Private Threads in a text channel. Names must be a single line of 1–100
  characters after trimming.
- `archived_threads` requests a page of public threads or, with `private: true`,
  private threads the user has joined. Pass the returned `next` as `cursor`
  until empty. Each `threads` entry includes `id`, `parent` (raw channel ID),
  `kind`, `name`, `private`, `archived`, `locked` and `can_reopen`. Reading a page
  does not join threads or update the channel list.
- `reopen_thread` takes `target` (thread ID). It verifies the current parent,
  membership for private threads, and permissions before setting only
  `archived: false`. A locked thread requires Manage Threads and stays locked.
  An already active thread is returned without writing.

Creating or reopening returns the confirmed active child chat with `thread`,
`parent` and `member` set. Neither action sends a message.
