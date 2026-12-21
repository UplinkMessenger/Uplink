# Uplink's bridges

The helper programs Uplink (github.com/Satellite-im/Uplink) runs beside itself to reach other chat networks, one Go
program per network, each speaking JSON lines over stdin and stdout:

| Folder | Network | Built on |
| --- | --- | --- |
| `signal/` | Signal | see its `SOURCE_URL` |
| `whatsapp/` | WhatsApp | see its `SOURCE_URL` |
| `matrix/` | Matrix | see its `SOURCE_URL` |
| `messenger/` | Facebook Messenger | see its `SOURCE_URL` |
| `instagram/` | Instagram | see its `SOURCE_URL` |
| `linkedin/` | LinkedIn | see its `SOURCE_URL` |
| `slack/` | Slack | see its `SOURCE_URL` |
| `discord/` | Discord | see its `SOURCE_URL` |
| `twitter/` | X | see its `SOURCE_URL` |
| `gmessages/` | Google Messages | see its `SOURCE_URL` |
| `telegram/` | Telegram | no helper: how TDLib, Telegram's own library, is built (`telegram/README.md`) |

Each folder is its own Go module with its own `LICENSE` and, where it has one, `PROTOCOL.md`. The account helpers'
shared protocol is in `ACCOUNT_HELPERS.md`. Uplink builds them with its `tool/build-*sidecar.sh` scripts.

## Licence

Uplink and the Matrix helper use the MIT License. The [WhatsApp helper](whatsapp/LICENSE) uses
GNU AGPL version 3 only. It uses whatsmeow (MPL-2.0) and go.mau.fi/libsignal (GPLv3). The other Go helpers
also use GNU AGPL v3. Each helper runs as a separate program and communicates with Uplink over standard
input and output. Each folder includes the helper's licence and a link to its source.
