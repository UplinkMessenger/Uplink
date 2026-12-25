# Loading states in the Flutter app

Show known content immediately. During a refresh, keep the last successful result visible. When a request finishes, show the result, an empty state, or a way to recover. Reserve skeletons for content that is still missing. Buttons that perform an action and transfers with measurable progress keep their activity indicators.

## Choosing a representation

| What is missing | What to use |
| --- | --- |
| A page body | Set `GhostPage.loadingLabel` and supply the body layout with safe stand-ins. The title, navigation, actions and footer remain available in both header layouts. |
| A custom page, card or component | Wrap its layout in `Boned`, or use `bonedWhile` to switch between the two states. The renderer uses actual text lines, pictures, controls and clipping. A reserved box with no drawable children still gets a shape. |
| A value or row | Use `BonedText`, `BonedRow`, or wrap only the missing control. Settings rows keep their normal spacing and separators. |
| A list | Use `BonedList(fill: true)` in a bounded viewport. For pagination use a short group at the end and leave the existing rows interactive. Chats also have `SkeletonChat` and `SkeletonCards`. |
| A picture | Prefer a cached thumbnail. Use `SkeletonPicture.frame` in a bounded slot, `sized` for an explicit footprint, or `localFrame` for a local thumbnail in a bounded slot. Supply an error fallback. |
| Custom drawing | Use `BoneWhole` for a single shape. For a drawing with internal structure, use a lightweight layout such as the Notes paragraphs or the world map outline. |

[Boned](../../lib/ui/common/boned.dart) still builds its child to obtain its layout. Use data-free stand-ins and check `Boned.within(context)` before requesting content for placeholder values. Keep editable documents and other side effects outside the placeholder. A [Skeleton](../../lib/ui/chat/skeleton.dart) groups related shapes under one animation and one accessible loading label. It honors reduced motion.

## Watching a circle sync

### Cold start in Uplink Review

In **Uplink Review** on Mac, click **Clear cache & resync** in the title bar, then **Clear cache and restart**. In a narrow window, use the circular arrows. The app restarts with empty Uplink conversation and circle lists, cleared space history and fresh chat and workspace lists for Discord, Slack, Messenger, Instagram, X and Matrix. The monitor starts at the bottom of the window and shows Uplink DM threads, circles, Discord servers and frame times. You can open a circle as soon as it appears.

The reset keeps sign-ins, drafts, pending sends, downloads and device keys. Only data available from the account, relay, linked networks or another online device can return. Services that keep their own local message databases, including Telegram and Signal, retain those databases. The previous local state and cleared files are saved under `~/Library/Application Support/Uplink Review/before-resync-*`. Each run keeps a separate recovery copy.

If Review restarts again within two minutes, the monitor resumes with fresh frame counters. The cache reset runs only once. Dismissing the monitor stops it from reopening.

For repeated measurements, choose **Replay circles and spaces only** from the same menu. Review keeps your memberships, DMs and connected services, clears local space history and member data, then restarts and requests the rooms again. This works when the account backup is temporarily unavailable. The monitor identifies the run as **Rooms only**.

Repeated resets can hit the relay’s hourly account backup limit. A linked device can also decline to send the same conversation history again. If the account list fails to arrive, open **Clear cache & resync** and choose **Use saved circle memberships** to test room replay without another reset. Review reads only the circle list from the latest recovery copy for the same account and device. Messages and member lists still come from the network. The monitor labels this mode **Using saved memberships**.

While watching a cold sync, check that the first circle replaces its placeholder in the rail and that its space names are usable while previews load. The first historical greeting should leave the roster skeleton in place. Once the rooms finish their initial replay, the member list and thread previews can appear together. A late notice about limited conversation history should appear below the chats without moving the first row.

The shortcut requires `--dart-define=UPLINK_REVIEW=true` in the isolated Mac Review build, which uses its own bundle identifier and profile with Keychain and production updates disabled.

### Replay a circle without restarting

In a build with developer mode, open **Settings → Developer → Clear cache and resync**. To reveal Developer, tap **Version** twelve times in **Settings → About**. Choose one circle or **All circles and spaces**. A full replay can transfer a lot of data.

The app clears its image and visual effects caches, invalidates the selected rooms’ message indexes and previews, and clears their last-join markers. It asks the relay for retained history and merges the replies with the saved records. Keys, drafts, saved messages, pending sends, downloads and unrelated chat services stay intact.

The floating monitor shows elapsed seconds, rooms that answered the initial request and incoming packets. A full sync can take over a minute. **Watching sync** means the initial requests returned and the monitor is still counting late batches. Leave it open through the sync. Tap the readout to move it between the top and bottom of the window. Close it with × to stop measuring. A slow frame means that either Flutter’s build or raster time exceeded one refresh interval. Peak shows the longest of those times. For a representative measurement, use a profile or release build on the target device.

The relay acknowledges a join before sending history and has no final history packet. An uncached chat waits up to 800 ms for a first response, then looks for a 250 ms pause between batches. The initial skeleton gives way after at most four seconds of replay so the chat can be used while more history arrives. A new invitation still needs its first signed list of spaces. **Incomplete** means at least one room could not refresh or was still busy.

The checks in [circle_sync_loading_test.dart](../../test/voice/circle_sync_loading_test.dart) cover the loading transitions, placement and monitor. [circle_join_gaps_test.dart](../../test/circles/circle_join_gaps_test.dart) exercises replay against an in-memory relay.

## Findings and checks

| Area | Behavior checked |
| --- | --- |
| Chat settings and Notes | Pending preferences leave known details usable. Earlier messages can arrive late without overwriting the note with stand-in text. Reopening a cached note shows the text immediately. |
| Workspaces and search | A changed query invalidates older responses during debounce. Cursor moves do not refetch people. Additional pages request presence for the new members. |
| Discord history | A first page uses chat lines. Loading an older page keeps messages visible, and a failed request restores the retry action. The list reads newest-first data without copying the whole history per build. |
| Files and media | List and grid share one pending thumbnail per file. Cached bytes bypass the queue. Only the waiting views update. Full-size pictures can open while decoding. |
| Marketplace | The first catalog check has a pending state before an empty result. An index by plugin ID avoids scanning the listing for each installed plugin. |

### List work

A Flutter widget probe used 1,000 rows of 50 logical pixels, the default list cache for the baseline, and the current non-scrolling skeleton list. It counted distinct row indices after layout and additional builder calls over 120 frames at 16 ms per frame.

| Viewport height | Previous rows built | Current rows built | Additional row builds in either run |
| --- | ---: | ---: | ---: |
| 149 | 8 | 3 | 0 |
| 600 | 17 | 12 | 0 |

The probe measures widget work. Device frame times, GPU cost and peak memory during long sessions still need profiling. Useful cases include scrolling an image-heavy archive, opening a folder with many uncached videos, and switching workspaces during a slow search.

### Repeating the checks

Run the focused loader tests from the Flutter app root.

```sh
flutter test --no-pub test/ui/common/boned_test.dart test/ui/common/boned_screens_test.dart test/ui/common/loading_states_test.dart test/ui/chat/skeleton_coverage_test.dart test/ui/chat/notes_screen_test.dart test/files/file_previews_test.dart test/market/market_discover_test.dart
```

### Visual comparisons

These commands write the loading and reference screenshots under `build/bones/`. Keep the name filter on the second command so unrelated reference images in the repository stay unchanged.

```sh
flutter test --no-pub --update-goldens test/ui/common/boned_screens_test.dart test/ui/common/boned_test.dart test/ui/chat/skeleton_coverage_test.dart
flutter test --no-pub --update-goldens --name 'the fixes form keeps|only an empty note|a pending network lookup' test/circles/claude_circle_screens_test.dart test/ui/chat/notes_screen_test.dart test/inbox/contacts_search_test.dart
```

Compare matching `-bones` or `-waiting` and `-real` frames at the same scale. The conversation and settings row sheets stack the two versions. Compare the leading edges of the first two rows, the composer, controls and section dividers. Text lengths and item counts can change with the data. The contact search example also captures an empty response after a multi-line hint.

The widget tests measure bounds in addition to rendering examples. The contact grid runs on phone and desktop in both reading directions. [Stream tests](../../test/ui/chat/stream_view_key_test.dart) hold a video renderer during startup and check that the skeleton never takes ownership of a live picture. [Sync tests](../../test/voice/circle_sync_loading_test.dart) simulate a late packet after a minute and check that the chat stays usable.
