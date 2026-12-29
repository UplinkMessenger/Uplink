# Native plugin connections

An installed tool can open a live connection inside Uplink. The Marketplace package contains the portable tool, artwork and metadata. A trusted adapter in the native app handles the external protocol. Adding an adapter requires an app build. Installing a package never runs downloaded Dart or JavaScript.

## Add a service

1. In `lib/plugins/live/providers/`, implement `LiveProvider`. Declare the program ID, publisher, version, exact digest, setup fields, permission copy and permitted HTTPS hostnames. Mark credentials and invite links as secret. Validate fields before opening a connection. Use `desktopOnly` for integrations that require a local desktop application.
2. Choose the smallest `LiveAccess` scope. `local` has no Space access. `post` uses a single private, writable Mixed or Agents only text Space. `moderate` works locally and can optionally use one private Mixed text Space. The owner and selected members can issue commands. Everyone in the Space sees the signed replies.
3. Implement `LiveSession.poll` and return a `LiveView` with the next refresh interval. Respect provider deadlines. Give each action a stable ID and revalidate it in `act`. Set `LiveRow.userText` for external text so Uplink leaves it untranslated. For commands, parse a bounded set of verbs. Close sockets and discard transient state in `close`.
4. Use `LiveContext.getJson` for HTTPS requests. Parse IDs from pasted links and construct the destination from fixed origins. The host rejects redirects, unapproved hosts and oversized replies. Set OAuth endpoints and scopes in `catalog.dart`. Use `token` for credentials and fixed `LiveFailure` messages for errors. Never include tokens, third-party error bodies or signed URLs in logs. Check `active` after asynchronous work.
5. Use `postOnce` with a stable event key for announcements. A delivery with an uncertain outcome stays reserved to avoid duplicates. Let the host verify the Space and delegation before sending. Never pass account keys or raw chat access to the portable tool.
6. Register the provider in `liveProviders`. Copy the canonical package to `test/fixtures/live/` and pin the SHA-256 of the canonical JSON with only the Marketplace-added `shots` field removed. The Marketplace signature still covers the full package. Any program change requires a new digest, review and a matching build.
7. Add provider, lifecycle and UI tests in `test/plugins/live/`. Run `flutter test --no-pub test/plugins/live`, `make check AREA=plugins` and `make analyze`. Use the exact fixture in Developer mode in a debug build for local testing. Production access requires an approved installation.

## Shipping the streaming adapters

| Service | Configuration | Behavior |
| --- | --- | --- |
| Twitch | Uplink includes its public client ID. Independent builds can set `--dart-define=UPLINK_TWITCH_CLIENT_ID=…` for their own public client registered with `http://localhost:42857/`. An explicit empty value enables manual entry. | Checks the connected channel. An active broadcast can immediately post its link and the voice invite in the selected Space. |
| YouTube Live | Select **Sign in with Google** on desktop or Android. A personal YouTube Data API key also works for public streams, including on devices without Play services. | Reads new questions from public live chat. Use the local controls or authorized Space commands. Replies stay in Uplink. |
| OBS | Enable authenticated WebSocket v5 in OBS on the same computer. Enter the local port and WebSocket password. | Reads streaming status and elapsed time. Reminders leave system notifications and stream controls unchanged. |

Browser sign-in uses PKCE. Only public client IDs belong in build flags. Connection settings and credentials stay on the device. Run one instance per connection to avoid duplicate announcements. A minimized desktop app can keep checking. Mobile updates pause in the background. Closing Uplink stops monitoring. Disconnect to clear the saved connection and revoke the Space grant. Delivered messages remain.

YouTube uses only `youtube.readonly`. Desktop builds include the public OAuth ID and use a dynamic loopback port on 127.0.0.1. To supply a different desktop registration, set `--dart-define=UPLINK_YOUTUBE_CLIENT_ID=…`. Android uses Google Play services and the installed app’s package name and signing certificate. Each distinct signing certificate needs its own Android registration, including a debug key or a different store signing key. Only an explicit connection can show the consent prompt. Refresh runs silently. While the Google project is in Testing, use an account on its test list.

The 1.1.0 packages retain offline tools on Uplink 0.17.2. Installing those packages alone on an older client cannot add the native host.
