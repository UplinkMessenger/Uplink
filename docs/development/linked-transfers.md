# Linked chats and file transfers

## Reply in a linked chat

Open **Linked chats** in the conversation menu. **Shared files and links** searches the eligible messages that are loaded on this device. Pick a source to narrow the list or a result to return to its message. No crawler opens the links.

**Since you last read** collects unread questions, decisions and files from the loaded messages. Dismissing an item only hides it for this visit. Use Undo to bring it back. The question and decision hints use English wording. The app filter leaves other sources unread and keeps their drafts intact. In Shared files and links, use the sender, date and file type filters together to narrow the results.

A reply follows the original account and chat. Typing or attaching a file also holds the destination, even if a newer message arrives somewhere else. Use **Send on** to change destinations. Each destination keeps its own text, reply and attachments while the composer is open. Check the preview before sending a plain-text quote. Reconnecting a service does not automatically send the draft.

The Rust core decides whether a destination can send, edit or reply. New scheduled messages also carry the selected endpoint. Existing scheduled records retain their earlier format. Signal and WhatsApp must positively identify durable attachments. Unknown or disappearing media stays out of the shared view.

## Keep a file available privately

Turn on Direct on two paired devices signed into the same account. Open the menu for an existing file and choose **Keep available on this device**. The one-hour option limits uploads to 256 KiB/s. The 24-hour option allows 1 MiB/s. Use **Stop sharing with my devices** to revoke the offer. Closing Uplink ends it too. The offer does not grant a new device access to the space.

To help other people, choose **Share with space members** on a file. To look for a copy, choose **Download from members**. Both are per-file choices. Peers can see each other's IP address when connecting directly. The relay can see a temporary room join. **Stop sharing with members** ends the offer on this device. Changing the original file or losing access also stops service. A private drive stays limited to paired devices.

The app checks the current signed roster or Circle record for named members and excludes bans and kicks. Verified Direct friends can use the default role with a proof of file access. A link or a room name alone does not authorize a connection. Other members need a signed role or owner record. They exchange signed introductions over a temporary room scoped to the file, and the response carrying the endpoint address is encrypted to the reader. Channel 4 admits only file streams. It gives no chat or friend privileges.

Direct uses Iroh channel 3 for paired devices and established friends. Each connection needs a current signed device card and the existing account proof. A paired device requests the opaque room, blob and chunk range. For all other devices the sender supplies a fresh challenge. The reader proves access to that exact file and range, bound to both node IDs, without transmitting the key or the file identifiers. Only sealed chunks are returned. A device that already knows the file can resume at a verified boundary and try another authorized provider or the usual Files relay. The complete file still passes the ordinary Files integrity check. Stopping an offer cannot recall saved copies.

## Use Torrents by Uplink

The optional desktop plugin requires Uplink 0.17.2 or later and a reviewed install of [Torrents](https://github.com/UplinkMessenger/team-plugins/tree/main/torrents) from the marketplace. Enable it in Plugins on this computer. A development copy cannot launch the worker. The team package declares only `core.torrents`. Uplink provides the controls and asks before contacting public peers. The switch does not travel to other devices. In Files, choose **Add torrent**, or use the same action on a received torrent attachment or a message containing a magnet link. Opening a message never joins a swarm.

- Local metadata can be reviewed offline. A magnet lookup requires network consent. Peers can see the connecting IP address and torrent identifier.
- Choose files and a local directory or a Files folder. A single selection supports Save As. The review checks names, conflicts, available space and upload and download limits.
- A download can upload verified pieces to peers while it runs. Continuing to seed after completion is a separate choice. Closing the plugin's page leaves the queue active. Disabling the plugin or changing account closes its worker. Interrupted transfers reopen paused.
- Files destinations use private staging. After verification choose **Upload** to send copies through the ordinary encrypted Files queue. Jobs keep the selected folder and preserve subfolders. If the original destination is unavailable, choose a new one before uploading. Removing the job clears its private staging and preserves completed local files and queued uploads.
- **Create torrent** freezes a local file, a folder or a Files selection. Folder snapshots skip dot files and dot folders. Review the file list before saving metadata or sharing a magnet. A recipient still needs a reachable seeder. Editing an original after review does not change the snapshot.

The desktop worker uses librqbit for public v1 torrents, with DHT and no tracker requests, local discovery, web API or automatic port mapping. Private torrents, v2-only torrents and symlinks are unsupported. It accepts at most 4,096 entries, 8 MiB of metadata and four active jobs. The worker uses the current user's filesystem permissions. The pipe is private to the app. No ordinary plugin pack receives process, filesystem or network APIs.

## Local checks

Build the worker from the app root. For a desktop debug run, set the absolute path in the environment inherited by Flutter.

```sh
cargo build --locked --manifest-path native/torrents/Cargo.toml
export UPLINK_TORRENTS_BIN="$PWD/native/torrents/target/debug/uplink-torrents"
cargo test --locked --manifest-path native/torrents/Cargo.toml
flutter test --no-pub test/torrents/worker_probe.dart test/torrents/transfers_test.dart test/ui/plugins_page/torrents_test.dart
flutter test --no-pub test/inbox/merged_chats_test.dart test/files/direct_files_test.dart
# Check a local team-plugins checkout against both the author SDK and the app.
UPLINK_TEAM_TORRENTS=../team-plugins/torrents/torrents.uplinkplugin flutter test --no-pub test/market/team_package_probe.dart
```

On Windows use the executable with the `.exe` extension. For two real Iroh nodes set `GHOST_P2P_LIB` to the local direct network library and run `flutter test --no-pub test/files/direct_files_iroh_test.dart`. The tests use both a paired account and distinct members who are not contacts. They do not need a production relay. The worker tests use generated bytes and isolated loopback peers with public discovery disabled.
