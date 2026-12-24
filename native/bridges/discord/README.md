# Uplink's Discord helper

A small program Uplink runs beside itself to reach the person's Discord direct messages and groups: signed
in with a code they scan with Discord's phone app, or with the token of a browser signed in to their account, then their chats, the history of each, messages as they
arrive, sending (words, replies, pictures and files), reactions, deleting your own message, read marks, and the
names and pictures of the people met.

**Discord does not allow this, and may disable the account.** Discord's terms forbid automating a user account
(it calls these "self-bots"): a program signed in as a person rather than as a bot. Discord may ask the person to
verify the account, sign the session out, or disable the account for good. Uplink says so, and asks the person to
agree, before signing in.

It is built the way [mautrix-discord](https://github.com/mautrix/discord) (v0.7.7) by Tulir Asokan and contributors
signs in as a person: on beeper's fork of [discordgo](https://github.com/bwmarrin/discordgo) (BSD licence), which
identifies to Discord's gateway as its website does in Chrome, with Chrome's TLS handshake through beeper's fork of
`req`. The Chrome transport (`compileTransport` in client.go) is mautrix-discord's own code, under the GNU Affero
General Public License 3.0, and this helper's own source is under the same licence (LICENSE). The licence asks that
whoever is given the program can have its source: SOURCE_URL is where it is published. Matrix and mautrix-discord's
bridge are not used. No cgo: the session is a JSON file, not a database.

Uplink itself is a separate program: it starts this one (`discord-sidecar --dir <folder>`) and talks to it
over its standard input and output, one JSON object a line (../ACCOUNT_HELPERS.md, and PROTOCOL.md for what is
Discord's own). The folder holds `session.json` (the token, readable by the person alone), `discord.log` and cached
pictures (`avatars/`). Nothing a message says is logged; nothing but the protocol is written to standard output.

Build (Go 1.26.12 or later, which go.mod names):

    CGO_ENABLED=0 go build -trimpath -ldflags=-s -o discord-sidecar .

Test: `go test ./...`

## Signing in

`link` signs in as Discord's login page does with its QR code (login_code.go, link.go; PROTOCOL.md): the person scans it with
Discord's phone app and approves, and Discord gives the helper a session of its own. Nothing is typed and no browser's session is
used. Discord often asks for a check that a person is there: the helper shows it on a page of its own at 127.0.0.1
(login_check.go), opened in the person's browser, and never answers it. One client makes the session and goes on using it, since
Discord ends one that is used under another browser's name than it was made under (seen by several projects since November 2026).
`unlink` signs such a session out at Discord.

`sign_in` is given `cookies`, as for the other helpers, with one entry named `token`: the account's token, from
discord.com in a browser signed in to the account (the website keeps it in its own storage, not in a cookie). Any
real cookies given beside it are taken and not used. A token missing, a bot's token, or one Discord refuses is an
error saying so. `unlink` forgets such a token here and does not sign out at Discord, which would sign the browser out
too; changing the account's password ends every token.

### The connection

Discord looks at how a connection introduces itself (its TLS handshake) and turns single imitations away. From 23 December 2026 it
answered the library's Chrome 133 over HTTP/2 with 403, code 40333. The handshake is now Chrome 155's, written out in `chrome/`, for the
API and the gateway alike, and the version the helper states is taken from there. When it is refused again: compare it with the current
Chrome's, and see what mautrix-discord does. The helper says `Discord is refusing Uplink's connection` where that happens.

## Servers

Each server the person is in is a workspace to the app, laid out as it lays out a Slack workspace (Uplink's
lib/inbox/workspaces.dart; PROTOCOL.md, Servers): `workspaces` lists them in the person's own order, `channels` a
server's text and announcement channels the person may see, in Discord's order under their categories, and a server
channel's `chat` carries what the layout needs (its server, category, topic, whether the person may write in it, its
slowmode, whether it is muted). What is muted in Discord (a server, a category, a channel, direct messages, for good
or for a while) is said with each, kept up as it changes there and as a mute runs out. Voice and stage channels are listed apart (`voice_channels`, below). Open threads are listed under their channels,
and a forum's posts in the forum's place. A person can start a public thread from a message or directly in a
text channel, or start a private thread in a text channel. Public and joined private archives load on request. Reopening a thread checks the latest
permissions and leaves its lock untouched.

The rest of what the app offers a Slack workspace is there too: a server's people (those met, and those Discord's
member search finds by name), profiles and presence, a direct message opened from a profile, typing marks both ways,
pins, Discord's own search, the server's emoji, a channel's topic and new channels. Messages carry bots' embeds, link
previews and polls as cards, and Discord's mentions of channels and roles, times and headings as words.

`chats` still lists direct messages and groups only: a server's channels come from `channels`, and a channel becomes a
chat (`guild:<server id>:<channel id>`, `group` true, titled `Server › #channel`) when a message arrives in it or the
app asks for its `history`. Every text channel the person can see is followed live, as the website follows the
servers it shows: as the gateway connects each server is subscribed to (a few seconds apart, so many servers are not
asked for at once), and showing a server's channels subscribes to it again where that has not been done.

One token is every server, so a server is never signed in to or out of on its own: `unlink` with a `team` is refused.

## Voice

The person can be in a server's voice channel as themselves (PROTOCOL.md, Voice): the helper speaks Discord's voice
gateway, its UDP transport and DAVE, and passes Opus audio and VP8 video over WebRTC on this computer
without transcoding. Where the channel allows video, sharing a screen replaces the camera on the same tile.
Stopping the share restores the camera if it was on.

For a separate screen stream with audio and camera, choose **Open Discord for Go Live** from a voice
channel's menu or the **Share screen** menu in a Discord call. This opens the channel in Discord. Join
there, switch on the camera, choose the screen or window and enable audio, then select **Go Live**.
The Discord client handles capture and broadcasting. Opening the channel alone starts no capture in Uplink.

Uplink's call screen is the app's own; to it, the helper stands where the relay
stands in an Uplink call. This is a user account in a call, which Discord's terms forbid as they forbid the rest.

## Not tried against Discord

Everything here was written from the library's source and mautrix-discord's, and is covered by tests that drive the
protocol against a stand-in for Discord (main_test.go): signing in, chats, history, sending, files, reactions,
deleting, read marks, downloads with an address that has run out, `who`, and the live events. Against Discord
itself only a refused sign-in has been run (a made-up token: the website's page, Chrome's handshake and the gateway
answered as expected, and the helper said "Discord did not take that token"). Nothing has yet been run signed in to
a real account. The least sure parts: sending files (`send_media`, Discord's upload-then-attach flow), whether the
server subscriptions (op 14, as mautrix-discord sends them) bring every channel's messages in large servers, whether
voice (written from Discord's documentation, disgo's voice gateway, dave-go and davey, and tested against a stand-in
voice server with real MLS and DAVE frames, voice_test.go; whether Discord takes the website's op 4 flags, plain UDP
from a person's session, and dave-go's join under the channel's group id are unconfirmed), working out who may see a channel from READY's roles matches Discord's own (a channel is shown where it can't be
worked out), the shape of the search answer (the website's, not documented), the member search's answer to a
person's session, the
unread counts, and whether Discord asks for a captcha when sending to someone new from here.

## Not yet

- A whole server's member list (only those met or searched for), and role colours.
- Hiding a server from the app's rail, and joining one from an invite.
- Creating forum posts and voting in polls.
- `receipt` from others: Discord does not tell anyone when others have read a message. Only the person's own reads
  in Discord's own app are said.
- A server's own emoji as a reaction is sent only given as `name:id` or `<:name:id>`; `:name:` alone is refused.
- Separate Go Live broadcasts, shared system audio, video codecs other than VP8, speaking on stage and direct-message calls.
- Voice messages as such (they arrive as audio files), stickers drawn as Discord's own animations (Lottie),
  a server's own emoji drawn as pictures inside a message's words (they are `:name:`).
- Signing in with an email and a password, or with the website's QR code: the token only.
