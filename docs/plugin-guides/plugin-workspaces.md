# Uplink plugins, workspace actions and connections

[Feature catalog](plugin-catalog.md) · [Plugin SDK](plugin-sdk.md) · [Marketplace review](marketplace.md)

This is the implementation guide for the selected fixes, settings migration and six workspace capabilities. No pilot plugin is included. Channel Forms remains on hold. The other nine ideas remain in the backlog.

## Where to find things

- Open **Settings** to manage the 15 core features. Messages includes Replies and Translate. Privacy & security includes Spam filter and Unknown numbers. Notifications & sounds includes Quiet hours. Voice & video includes Record call, Scribe and Auto leveler. Presence includes the two activity sources. Wallet has its own controls.
- Cleaner is under **Storage** and Performance is under **Developer**. Eleven optional tools, including [GitHub](../app/github-previews.md), Live captions and Human check, remain in Plugins.
- Use **Connections** or the network's Marketplace entry to connect, manage or disconnect. Both read the same device choice. A circle-only feature directs an administrator to a circle. The catalog records each destination, default and scope.
- Existing feature IDs, preference keys and per-circle choices stay in place for the entire move. There is no bulk enable step or destructive conversion to reverse on rollback. The internal registry still runs features in their new settings homes. Existing opt-ins for recording, downloads, activity sharing and Wallet still apply.

## Fixes

Before sending or retrying an automated challenge, Human check verifies the destination. Workspace channels, threads and forums are ineligible. Discord uses local review even for direct requests. Secondary inbox views can include an item already filed elsewhere, preserving its primary category and unread count. Scope hints cover device, circle, administrator, connection and availability requirements.

The [catalog test](../../test/plugins/plugin_release_test.dart) compares the registry with the checked-in inventory and help. Run `flutter test --dart-define=UPDATE_PLUGIN_CATALOG=true test/plugins/plugin_release_test.dart` after an intentional inventory change and review the diff. The [audit fixtures](../../test/plugins/plugin_checks_test.dart) cover overlapping views and the disclosure comparison.

## Slack and Discord

### Conversations

- Slack direct messages and group DMs appear in **Messages** and in their workspace. Public and private channels stay in the workspace. Linked conversations keep one row in Messages.
- Replying in a linked chat keeps the selected message's account, conversation and reply target for text, captions and files. If a send fails, check the draft and any remaining files. Cancel the reply before choosing another network.
- In a workspace, type `@` to choose a person or `#` to choose a channel. Use **Find roles** in Discord or **Find user groups** in Slack and review the group before sending. Pasted names and broad mentions such as `@everyone` stay plain text. **Notify author** is a separate choice for Discord replies.
- **Reply in thread** in Slack opens cached replies and fetches more on demand. Reading the channel leaves unread replies in other threads alone. Use **Also send to** to share a text reply with the channel.
- In Discord, **Open thread** and **Back to original** connect a public thread to its known starter. Choose **Start thread** on a message or in a text channel’s menu, enter a name and confirm. The new thread is visible to people who can see the channel. Use **Start private thread** in a text channel to restrict access to invitees and moderators. In announcement channels, start from a message.
- Choose **Archived threads** in the channel menu to browse public threads or private threads you’ve joined. Select **Reopen** and confirm. Uplink opens the thread without sending a message. Reopening a locked thread requires Manage Threads and keeps the lock in place. **Threads & forums** also lists known threads and links to archived forum posts. Creating forum posts still opens Discord. Older helpers keep their existing Discord links until updated.
- **Mentions & replies** uses loaded messages in the selected workspace. Its filters show direct mentions, replies to you and followed conversations. Muted conversations are excluded. Search, pins and notifications can open a specific message. A missing message may still be unavailable after a bounded history request.

These changes use existing connections and grant plugins no additional access. The [integration tests](../../test/ui/inbox/discord_slack_test.dart) use synthetic accounts and helper responses.

Choose **Save source on this device** or **Follow changes on this device** on an eligible workspace message. Use **Saved sources** in that workspace to check status, open the source or remove it. The composer shows **Forms** only when an eligible form is installed and enabled. A user can try a form with sample data from the review screen without connecting an account.

| Capability | Contract |
| --- | --- |
| P1 · Conversation links | A reference binds provider, account, workspace, chat, parent, thread root and message IDs. Reopening checks membership, visibility, connection and the local message cache. Missing originals report an unavailable or stale source. The resolver never guesses from names. |
| P2 · Scoped permissions | A host grant binds one plugin instance, action and destination. It expires after 15 minutes, can be used once and is checked again on confirmation. Changing the account, disabling the plugin or losing access invalidates pending actions. |
| P3 · Open, form and draft | The host shows the destination and previews the combined draft. It rechecks the composer and write access, including slow mode, before insertion. A changed composer or cancellation preserves the user's text. Sending is a separate user action. |
| P4 · Private collections | Each plugin can keep 50 references per account and provider. Lists are scoped to the workspace. Records in the local provider cache contain IDs, a short label, status, expiry and recent revision hashes. Message bodies and grants are excluded. Entries expire after 90 days and clear on sign-out. The owner can inspect and remove them. |
| P5 · Reviewed forms | The SDK form module and legacy `ghost-plugin/2` packs request only `write`. One template uses one to eight text, number or choice fields exactly once each. The kit and app validate the form. The relay checks the envelope and retains its legacy form validator. The host renders literal text and reviewers can preview it. A form gets no history, SMS rules, provider handles, new network access or send action. |
| P6 · Selected changes | The host records status for explicitly followed items from events already received, including edits, reactions, Slack thread replies, Discord quotes and replies in accessible Discord threads with known starters. It remembers up to eight revision hashes. Deletion is terminal. A restart or interrupted stream can leave gaps, shown as **Updates may be missing**. Following respects mutes and access. |

Compiled tools can check for [WorkspaceActions](../../lib/plugins/workspace_access.dart) on the [workspace host](../../lib/ui/workspace/workspace_pages.dart). The [form UI](../../lib/ui/workspace/workspace_tools.dart) keeps form packs separate from those compiled tools. Use the [author guide](../../website/docs/pages/build-a-plugin.html) and **Developer → Plugins in development** for local review. Existing text packs use `ghost-plugin/1`.

**F2 remains open.** The general policy for expanded permissions during updates and restores is unchanged. Review that policy before distributing forms with broader effects. Keep any pilot decision separate.

## Optional network delivery

The app retains the connection controls, provider-specific UI and host bridges. All eleven connections have separate runtimes. Opening the catalog or receiving a synced preference alone should download nothing. A device with an existing local session can resume it. Disconnect stops the runtime and removes its managed desktop download. Android manages installed packages separately.

- **Desktop.** Release clients use the platform pins in [helper_pins.g.dart](../../lib/inbox/helper_pins.g.dart). The store verifies size and SHA-256, handles cancellation and retry and reuses a verified local copy offline. The [publisher](../../tool/release/release-helpers.mjs) builds or imports the artifacts separately. Unsupported platform and provider combinations remain unavailable.
- **Windows.** The workflow signs the helpers alongside the app, then removes them from the installer and uploads the helper artifact with a source and digest record. If a pin is stale, the workflow can still produce this artifact. Use the publisher's `--take windows-x64=<folder>` path to verify the signed files. Publish the helpers and rebuild the app with the resulting pins before releasing the installer.
- **Teams and Google Chat.** The app launches each desktop client as a separate process. Release builds need published pins and the corresponding installed-app configuration through `GHOST_TEAMS_CLIENT_ID`, `GHOST_GCHAT_CLIENT_ID` and `GHOST_GCHAT_CLIENT_SECRET`. Local compilation and fixture tests do not publish these clients or exercise live OAuth.
- **Android ARM64.** The [release builder](../../tool/release/release.mjs) builds Telegram, Signal, WhatsApp, Matrix, Messenger, Instagram, Discord, X and Slack with every release, publishes them beside the desktop helpers and names each one's SHA-256 and size to the app. The app downloads one when its network is connected, verifies it and keeps it in its own storage. Android refuses to run a program from there directly, so the app starts it through the system linker. Builds are reproducible, so an update fetches a helper again only when it changed. Teams and Google Chat have desktop clients only. Web and restricted store builds retain their exclusions.

## Reproduce the local checks

Run from the app checkout on macOS or Linux with the Flutter dependencies installed.

```sh
mkdir -p build/adapters
dart compile exe tool/adapters/teams.dart -o build/adapters/teams-sidecar
dart compile exe tool/adapters/googlechat.dart -o build/adapters/googlechat-sidecar
flutter test --dart-define=CHECK_ADAPTER_BINARIES=true test/inbox/adapter_delivery_test.dart
flutter test test/plugins/plugin_release_test.dart test/inbox/human_check_test.dart test/plugins/plugin_checks_test.dart
flutter test test/ui/workspace/workspace_capabilities_test.dart test/ui/workspace/slack_workspaces_test.dart test/inbox/discord_servers_test.dart
flutter test test/inbox/inbox_teams_test.dart test/inbox/inbox_google_chat_test.dart test/inbox/helper_publish_test.dart
(cd packages/uplink_plugin_kit && dart test)
(cd services/relay && dart test test/market*_test.dart)
cmp packages/uplink_plugin_kit/lib/forms.dart services/relay/lib/market_form.dart
node website/tool/build-docs.mjs --check
```

Before shipping, test signed artifacts on each target. Start clean, browse without fetching, connect only one network, interrupt and retry the fetch, restart offline, then disconnect. Repeat with an existing session and a synced choice on a second device. On Android also test connecting, updating the app and disconnecting on hardware. Check real workspace access loss between preview and insertion. A debug APK inspection and a local helper fixture cannot establish those release results.
