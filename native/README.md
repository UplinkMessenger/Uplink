# Native code

Libraries and programs the app uses that aren't written in Dart. The scripts in [tool/build](../tool/build/) build them.

| Folder | What it is | Language |
| --- | --- | --- |
| [bridges](https://github.com/UplinkMessenger/bridges) | Helper programs that reach other chat networks, one folder each. Most are AGPL-3.0 | Go |
| [p2p](https://github.com/UplinkMessenger/p2p) | Direct connections, Tor and post-quantum keys | Rust |
| [uplink_compute](uplink_compute/) | Search, history and picture work too heavy for Dart | Rust |
| [uplink-update](uplink-update/) | Compares an update with what is installed, so only the changed parts are downloaded | Rust |
| [link-check](link-check/) | Checks that a link helper connects two devices. Not in the app | Rust |
| [voicefx](https://github.com/UplinkMessenger/voicefx) | Noise removal and voice effects for calls | C and C++ |
| [wireguardkit](wireguardkit/) | WireGuard for Apple devices, for the VPN | Swift and Go |
| [media](media/) | The video player's libraries, built from pinned sources | Build scripts |
| [whispers](whispers/) | Mutes the microphone for a call while the person whispers to someone, in WebRTC's capture hook | C |

`bridges`, `p2p` and `voicefx` are [repositories of their own](../docs/development/repos.md#parts-pinned-from-their-own-repositories), each pinned here at one commit. `make bootstrap` fetches them.

A bridge's version is the hash of its folder. Any change there, even to a comment, means building and publishing that helper again. [helper_pins.mjs](../tool/lib/helper_pins.mjs) has the details.

`vendor` folders, `voicefx/rnnoise`, `voicefx/signalsmith` and `wireguardkit/Sources` are other people's code. Keep them as they came.
