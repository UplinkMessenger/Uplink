# Run a chat room from the command line

> Use the Uplink CLI to create a room, read messages, post from a script and manage moderators.

`uplink` makes a space for your platform and runs its chat from a terminal, a script or a server, with no code of your own. It is built on the Rust library and speaks to the same relays as the app.

```sh
cargo install uplink-cli
```

## Make a space

```
$ uplink new "Acme Lobby" --key-file owner.key
# New key saved in owner.key. Keep this file private.
UPLINK_SPACE=https://satellite.im/join/#…
```

Back up `owner.key` in a password manager. Set `UPLINK_SPACE` to the printed link and pass `--key-file owner.key` to owner commands. An existing file supplies the owner for a new space. Use a separate key for a bot. `--kind voice` (or `files`, `open`) makes another kind, and `--relay relay.acme.example` puts it on [a relay of your own](https://uplinkmessenger.com/docs/sdk/spaces/#relay).

## Every command

| Command | What it does |
| --- | --- |
| `uplink new <name>` | Prints the space link. Use `--key-file owner.key` for the owner. `--kind`, `--relay`. |
| `uplink keys` | Use `--key-file bot.key` to create a private file. Existing files are refused. |
| `uplink id` | The id of `UPLINK_KEY`: what others see you as. |
| `uplink info [<link>]` | What a link holds: its name, kind, owner and relay, as JSON. |
| `uplink tail [--for <s>]` | The chat as JSON lines: what is held, then what comes, for `s` seconds or until stopped. |
| `uplink send <text>` | Writes a message. `--reply <id>` answers one, `--thread <id>` puts it in one's thread, `--embed <json>` puts a card under it ([Cards in messages](https://uplinkmessenger.com/docs/sdk/embeds/#cli)). |
| `uplink people` | Who is there now. |
| `uplink roster` | The roles, as the space's signed roster says them. |
| `uplink role <id> <role>` | Gives someone a role: `moderator`, `member`, one of the space's own, or `admin` (the owner alone). |
| `uplink ban <id>`, `unban <id>` | Puts someone out and keeps them out, or lets them back. |
| `uplink remove <id>` | Puts someone out now; they may come back. |
| `uplink mute <id>`, `unmute <id>` | Mutes someone's microphone in the space's calls, for everyone. |
| `uplink delete <message id>` | Takes a message away. |
| `uplink keep` | Stays in the space, coming back when the connection drops: hands the history and the roster to whoever comes, and says the roster again now and then. Run it on a server ([A global chat](https://uplinkmessenger.com/docs/sdk/global-chat/) has a systemd unit). |

Moderating commands answer with a line of JSON such as `{"ok":true,"did":"ban","id":"77d0…","role":null,"rosterVersion":4}`, and stop with an error if your key's role doesn't allow it.

## Options and the environment

| Option | Or | What |
| --- | --- | --- |
| `--show-key` |  | Explicitly print a newly generated secret. Avoid this in scripts and recorded terminals. |
| `--key-file <path>` |  | Your key, in a file of its own: 64 hex digits, or a line `UPLINK_KEY=<hex>`. Otherwise `UPLINK_KEY`. |
| `--key <hex>` | `UPLINK_KEY` | Your key: 64 hex digits. Given as an option it stays in the shell's history and the list of running programs, so use a file or the environment. |
| `--state <dir>` | `UPLINK_STATE` | Where the space's roster is kept between runs. Otherwise beside the key file, or `~/.local/state/uplink`. |
| `--space <link>` | `UPLINK_SPACE` | The space's link. |
| `--hub <url>` | `UPLINK_HUB` | The relay's hub. Otherwise the relay the link names, or `wss://satellite.im/hub`. |
| `--name <name>` | `UPLINK_NAME` | The name you write under. Otherwise the space's name. |
| `--allow-v1` | `UPLINK_ALLOW_V1=1` | Disabled by default. Use `1` to opt in. `0`, `false` and `off` keep it disabled. The flag signs in to a hub that offers only the older sign-in, which names no hub: that hub could answer as you elsewhere. |
| `--allow-insecure` |  | Takes a `ws://` hub that isn't on this machine. |

## Reading the chat from a script

`uplink tail` prints one JSON object a line, so anything that reads lines can follow a space:

```
{"type":"message","id":"9c1f…","from":"3f9a…","name":"Ada","text":"hi all","at":1765400000000,"edited":null,"replyTo":null,"thread":null}
{"type":"edited","id":"9c1f…","text":"hi, all"}
{"type":"deleted","id":"9c1f…"}
{"type":"hello","id":"3f9a…","name":"Ada","username":"ada"}
{"type":"left","id":"3f9a…"}
{"type":"roster","version":5}
{"type":"reaction","id":"9c1f…","from":"3f9a…","emoji":"🔥","on":true}
{"type":"members","version":3,"epoch":2,"count":120}
{"type":"removed","banned":false}
{"type":"closed"}
```

For example, every message that mentions your product, into a file:

```
uplink tail | jq -c 'select(.type == "message" and (.text | test("acme"; "i")))' >> mentions.jsonl
```

---

This page on the web: https://uplinkmessenger.com/docs/sdk/cli/
