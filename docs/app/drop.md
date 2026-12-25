# Drop and Share Location

Uplink 0.14.6 adds two native features. Each package declares one capability, with no executable code or return channel. The signed declaration and the implementation are reviewed separately.

| ID | Name | Permission | Entry point |
| --- | --- | --- | --- |
| `drop` | Drop | `core.drop` | Plugin settings or the friend attachment menu |
| `sharelocation` | Share Location | `core.sharelocation` | Pin in a one-to-one friend chat or Plugin settings |

Both sides need the corresponding reviewed plugin enabled, an unlocked Uplink client on its own network and connectivity during transfer. Friends verify each other's current safety numbers. Account delivery uses the signed-in account's devices with Drop enabled. The hub must vouch for the sending device and the account must recognize it. The web client and App Store build do not offer these native plugins.

## What gets sent

- Drop sends text and links up to 16 KiB or up to five files of at most 512 MiB each, subject to relay limits. A Mac file drop on a recipient stages the selection. Send confirms it. Files use the chat file store with a fresh channel seed, independent file keys and encrypted chunks. Only the encrypted parcel carries the file card. Saving verifies the digest, including cache hits. File contents and photos may contain metadata such as EXIF.
- Receive Drop defaults to Command or Control + Shift + J. It copies the newest text from your own devices, opens Drop for files, or requests clipboard text. Only a foreground Drop page armed for a single request within two minutes may answer. A friend cannot request your clipboard. Text you copy can remain in clipboard history.
- Share Location sends a single point with no live updates. Area mode rounds latitude and longitude to two decimal places before the transfer. The size of a degree of longitude varies by latitude. This is a coarse grid, not a guaranteed anonymity radius. GPS requires a user action. Linux supports manual entry and the map picker.
- Street maps are opt-in. Loading a map makes ordinary HTTPS tile requests through the app's HTTP configuration. OpenStreetMap can infer the area and zoom and see the connecting IP. Tile contents can remain in the app cache. No location name lookup, account identifier or raw marker is sent along with a tile request. See [OpenStreetMap attribution](https://www.openstreetmap.org/copyright) and the [tile policy](https://operations.osmfoundation.org/policies/tiles/).

## Transport and limits

The sealed route authenticates the peer. A fresh receiver key is required for a push. The app derives an additional authenticated encryption key from ephemeral P-256 keys, binding the feature, direction, transfer ID, identities and device IDs. A receipt must echo a random proof from inside the encrypted payload. One receipt confirms at least one device accepted the item. It says nothing about who saw it. Clipboard pulls use a fresh requester key and expire after 15 seconds. Requests and responses are bounded and deduplicated.

The inbox holds at most 32 items for up to 15 minutes in memory. Dismissal, lock, loss of permission and account changes invalidate access. The app does not write these parcels to chat history. Relay ciphertext, downloaded file caches, OS clipboards and copies recipients make have separate lifetimes. A sender cannot revoke a saved copy.

## Review

Run `flutter test test/drop/drop_test.dart test/friends/file_card_test.dart test/market/market_submit_test.dart`, the relay marketplace tests, and the website plugin tests. Verify the reviewed bytes against the canonical package under each plugin directory. For a live-device test, check a verified friend pair and two devices of one account. Confirm that disabling either plugin, changing accounts or locking the app interrupts pending transfers. Check that opening the location sheet makes no tile request or GPS prompt until the corresponding action.
