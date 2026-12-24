# Discord profile verification on desktop

This pilot verifies the Discord username in the system browser and displays it in Uplink. It runs independently of the chat plugin, requires no Chrome extension, and leaves messages, servers and the public Uplink profile untouched.

## Configure a build

1. In the [Discord Developer Portal](https://discord.com/developers/applications), select a test application. Under **OAuth2**, register this exact redirect and save the changes.

   `http://127.0.0.1:53942/discord/callback`

2. If `desktop-oauth.local.json` does not already exist, copy [desktop-oauth.example.json](desktop-oauth.example.json) to that name at the repository root. Paste the public client ID into `UPLINK_DISCORD_CLIENT_ID` as a quoted string. Never include a client secret, bot token or browser credentials. The local file is ignored by Git. Flutter embeds build defines in the app.
3. Launch from the repository root with `flutter run -d macos --dart-define-from-file=desktop-oauth.local.json`. Use the corresponding desktop target for Windows or Linux. Rebuild after changing the ID. A build without the ID hides this pilot.

Keep `"GHOST_DESK_UPDATES": "off"` in the pilot's JSON file. This disables the startup and background updater in that build, including when launched from Finder. Regular builds without this configuration retain their usual update behavior.

## Try it

Open **Settings → Devices & chat apps → Connections** on a desktop with its own Uplink account. Choose **Verify with Discord** in the **Discord profile** section. Approve the profile request in your default browser. Uplink updates when the browser returns to the local callback. On macOS, Uplink brings its window forward.

The label **Last verified as** records the most recent successful check. Verify again to update it. **Forget verified name** clears the saved label on this device. Manage any continuing authorization separately under **Authorized Apps** in Discord. Declining, cancelling or timing out preserves the last successful result.

## Data and testing

Uplink requests only `identify` using [Discord's authorization code flow](https://docs.discord.com/developers/topics/oauth2) with S256 PKCE. A one-use listener bound to IPv4 loopback checks the return path and state. Uplink exchanges the code directly with Discord, reads the current username and discards the grants. No token is saved or synced. Only the username goes to the desktop account's local store. A name is a display label and must never be used as proof of account ownership elsewhere.

Local tests simulate Discord, including accepting or declining authorization. They exercise the registered callback URL for configured builds without sending the public ID to the test server. To run them, use `flutter test --dart-define-from-file=desktop-oauth.local.json test/inbox/discord_oauth_test.dart test/ui/inbox/discord_profile_check_test.dart`.
