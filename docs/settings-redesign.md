# Uplink Settings redesign proposal

**Give everyday tasks nine predictable places.** Put a labelled Plugins button beside the Settings title. Keep direct links to enabled plugins below the main list. On a phone, make it possible to find notification previews, pair a computer or change the theme without scrolling past unrelated controls.

This proposal records the design targets for the Uplink client. The app now shares Graphite navigation, controls and spacing across Settings, Circle settings and the plugin catalog. The voice test shows the last 42 microphone samples while it runs. The catalog opens on Discover, keeps search across tabs and shows Updates while updates are pending or that tab is open. The order below is a design judgment, based on the work each task takes in the current UI. It has not been validated against usage data. All counts refer to destinations, including the Plugins button and profile row. They exclude the variable list of enabled plugins and developer-only entries.

| Reference configuration | Today | Proposed |
| --- | ---: | ---: |
| Phone in the [core settings test](../test/settings_test.dart), without plugin or inbox sources or relay hosting | 12 | 9 |
| Same phone with Plugins, Connections and Host Relay available | 15 | 10 |
| Desktop with all applicable sources present, including a linked phone, Google Messages, local cache, updates, own routes and hosting | 18 | 10 |

The biggest improvement should be **what fits on the first screen of each page**. A smaller index alone can make the problem worse. Today [Appearance](../test/shots/5-settings-appearance-light.png) offers four tools for creating or importing looks before Theme. [Messages](../test/shots/5-settings-notifications-dark.png) puts a tick glossary above notification previews. [Voice and video](../test/shots/19-voice-settings-light.png) separates the microphone from its level and test. These captures illustrate the layout. The [live registry](../lib/ui/settings_panes.dart) and [platform sources](../lib/desktop/ui/desk_settings.dart) determine the current inventory, since the captures span different builds.

## Settings home

Keep Settings in the Graphite Core shell. On desktop, the workspace rail stays visible with the gear selected. Put the Settings title and a quiet **Plugins** action on one line, with a count only for pending updates. Let the action wrap at large text sizes. Give search its own line. Follow it with the profile, four rows under **Preferences** and four under **App & connections**. These captions help people scan the list without adding a navigation level. Keep enabled plugins at the end.

| Order | Destination | Icon in Uplink | What moves here |
| --- | --- | --- | --- |
| Header | Plugins | `puzzle` | Catalog, installed plugins, updates and author tools |
| 1 | Profile & account | Avatar or `circleUser` | Me, Friends joining, Wallet |
| 2 | Messages | Round chat outline, with `messageSquare` as fallback | Writing, reactions, summaries, receipts and Archived |
| 3 | Notifications & sounds | `bell` | Notifications from Messages, Sounds from Appearance |
| 4 | Voice & video | `headphones` | Devices, testing, levels, processing and quality |
| 5 | Appearance | `palette` | Theme, look, text, bubbles, background, emoji and effects |
| 6 | Privacy & security | `shieldCheck` | Privacy and Security together, with separate controls for each |
| 7 | Devices & chat apps | `link` | This phone, Computers, Your phone, Connections and Google Messages |
| 8 | Routes & VPN | `route` | Routes, VPN and Host Relay |
| 9 | General | `slidersHorizontal` | Language, Keyboard shortcuts, local storage, Updates, About and developer tools |

Use the same plain, round-ended outline icons as the Graphite space tree. The table gives the intended meanings. Some [existing icon names](../packages/uplink_icons/lib/lucide.g.dart) resolve to Phosphor duotones, so check the rendered outlines against the shared app icons. Keep the active preset's icon treatment for other looks. Reserve the globe for VPN, the server for hosting, a keyboard for shortcuts and a key for credentials. Use actual service marks on account rows and credit the icon sets shipped in About.

**Keep the list stable.** Lead with the person's avatar and username, or “Set up your profile”. Other rows get a single line by default. Show a short status only when it changes a decision, such as “Off in Android”, “Pairing needed” or “Update ready”. Never use “Privacy · Off” to describe usage sharing. The current [folded summary](../lib/ui/settings.dart) uses the first visible child's value. Replace that rule with explicit summaries. Route the existing unseen-friends count to Profile and updates to Plugins.

**Keep direct plugin access.** End with “Plugin settings” and a count of configurable, enabled plugins. Show up to three names directly, alphabetically, and a “Show all” disclosure for the rest. Remember expansion. Automatically reveal the current plugin, even when opened from search or the Settings menu. Hide the group when empty. The header button always goes to the catalog. A plugin name opens its own preferences immediately.

## Page designs

### 1. Profile & account

| Current surface | Proposed treatment |
| --- | --- |
| Me, Profile, Friends | One editable identity row with photo, name and handle. Put the verified number and Friends with pending count below it. Keep the username setup path when signed out. |
| Account and devices | Show pending approval or an unknown device above everything else. For signed-out users, pair “Sign in” with “Create account”. For signed-in users, show signed-in devices, add device, backup and recovery. Keep authentication and confirmation steps in their existing flows. Link to this list from Devices, labelled “Account sessions”. |
| Linked accounts, Being found, Friends joining | Call this page **Find friends**. Split “Who can find me” from “Notify me when friends join”. Show verified handles with service marks and status, followed by watch lists, additions and recent matches. Explain who is notified next to the switch. Distinguish proving a handle here from connecting chats in Devices. |
| Wallet | A single Wallet row opens the existing wallet, even when the plugin is off where supported. Lead with active wallet and network, then balances and the existing transfer actions. Group copy and QR beside the address. Put switching, connecting and disconnecting wallets together. Keep amounts off the Settings list. Preserve entry from VPN and chat. |
| Data removal | Rename “Remove everything about me” to “Clear linked details and watch list”. Spell out whether it also removes the number before confirmation. Keep Delete account, local sign-out and key recovery distinct. |

### 2. Messages

Put **Enter sends**, **Faces to emoji**, **Attach reactions** and **Confirm swipe to delete** together. Show “Off deletes immediately” beside the last switch when relevant. Put **Archived chats** here with a count and retain the existing archive screen. Keep a small link to phone messaging setup for people looking for RCS.

| Detail | Proposed treatment |
| --- | --- |
| Summaries | Master switch and dependent chat-map switch. Show the local model as a single row with size and Download, Stop, Retry or Delete according to state. Keep its progress visible. Explain unsupported states where they occur. |
| Receipts | Keep Delivery reports and Read receipts inline on supported phones. Preserve “Picture and group messages only” on Read receipts. Replace four glossary rows with one sample sent bubble and a “What the marks mean” disclosure for sending, sent, delivered, read and encrypted. |
| Texts, RCS, Google Messages | Move setup and diagnosis to Devices & chat apps. Show a single status link here when setup is incomplete. Keep the link searchable by all three names. |

### 3. Notifications & sounds

Lead with a **sample notification** using fictional text. Switching previews off turns the body into “New message” and leaves the sender visible. If Android blocks delivery, replace the sample with a short explanation and **Open Android settings**. Keep saved preferences visible. Do not imply that a local switch overrides the OS.

| Detail | Proposed treatment |
| --- | --- |
| Alerts | Previews, copy-code button, space mentions and circle joins in four plain switch rows. Put sound and vibration, conversation bubbles and the OS bubble setting together under Android. Show Google Messages alert replacement and silencing only in the paired mode that needs them. |
| Calls while closed | Keep “Ring when the app is closed” by alerts. Surface the battery cost and the sleep permission when needed. Link from Calls to this same control. |
| Sounds | One master switch, labelled play buttons for Message and Ring, then a relative level slider with a Mute sound sample. Keep the slider's scope explicit. It affects the other sounds. Where only in-app sound controls exist, title the page **Sounds** and omit the alert sample. |

### 4. Voice & video

Give the **microphone strip** the device picker, input level, percentage and Test button. Reuse the existing test meter and “Hear yourself”. Start capture only on Test and stop it on exit. Show the existing in-call restriction in place. Follow with speaker and output level, then camera and maximum video quality. Where boost exists, mark 100% and label values above it. Respect each platform's device and level limits.

Keep noise suppression and Music mode visible. Put bit rate, stereo, echo cancellation, automatic gain and lowering other sounds under **Audio processing**. When Music mode overrides them, show the effective settings and why they are locked. Keep the Windows sound link, call-only direct-connection control and a shortcut to Push to talk where applicable. During calls distinguish changes that apply now from those for the next call.

### 5. Appearance

Put **one live chat sample** first. Graphite Core starts with two left-aligned messages, small avatars, names, timestamps and read marks on a plain chat surface. Changes to look, background, font, size and bubble colour update the same exchange. Under **Display**, put System / Light / Dark, the current look, font, text size and Animations. Use **Chats** for bubble swatches, background, emoji and effects, and picture borders. A fixed-brightness look gets its actual value and an explanation. The Look row opens Manage looks.

| Detail | Proposed treatment |
| --- | --- |
| Look and textures | Open one gallery with the current look checked. Use existing look thumbnails. Put compatible textures and resource packs next to their look, with download state. Keep custom looks separate from incompatible textures. |
| Animations | Use Off / Subtle / Playful in one segmented control. Device reduced motion takes priority. Keep interface movement separate from chat effects. |
| Create and import | One “Manage looks” entry for creating, editing, sharing, pasting a code, opening a file and Custom CSS. Preserve the CSS enable switch, example, errors, import warning and preview. Expose file actions only where supported. |
| Chat background | A full-width preview above None, wallpaper, washes, solids, custom colour, pictures and shared choices. Show scope, inheritance and sync when opened for a particular chat. |
| Emoji and frames | Show the selected set as a short sample. Open a list with identical sample characters for every available set, one checkmark and a single explanation. Put Large emoji here. Move picture borders to the chat display options. |
| Effects | Keep the master switch and one “Preview effects” row. The gallery shows a named tile and trigger example per effect. Play once on explicit request, respect reduced motion and keep all triggers searchable. |

### 6. Privacy & security

Use two short groups. **Protection** starts with App lock, encryption method, IP visibility and Encrypted texts. **People and data** contains Blocked, Pay to DM me, Reports and Share usage. Use named states such as “Locks after 5 min” over a score. Keep any recovery warning and the existing start-over path visible. Move Archived to Messages.

| Detail | Proposed treatment |
| --- | --- |
| App lock | A setup action when unset. Once enabled, show the timeout picker, biometrics where available, authenticator, change PIN and Lock now. Disabling still opens the existing verification flow. |
| Encryption method and Encrypted texts | A two-choice method picker with costs and coverage available inline. Distinguish this device's choice from an account-wide effective state. Keep SMS discovery, waiting and active contacts, key details and confirmed replacement on the separate Encrypted texts page. Link the key from Profile. |
| IP visibility | Keep “Mask my IP from friends” separate from “Hide from relay”. Show Off / Another relay / Tor as a single-choice list for the latter. Report connecting, failure and effective masking in words. Preserve setup prompts and availability. VPN has a different scope and lives in Routes. |
| Blocked, Reports, Pay to DM me, Share usage | Counts open the existing lists. Keep network identity beside blocked names and device-only scope beside reports. Show the price and who pays beside the DM switch. Explain what is shared beside usage consent. Keep the controls behind their existing eligibility checks. |

### 7. Devices & chat apps

Use two lists, **Your devices** and **Chat apps**. A signed-in account session, a phone forwarding texts and a linked chat service are different relationships. Label each by its purpose. Never make a user choose between two identically named sign-in paths.

| Detail | Proposed treatment |
| --- | --- |
| Computers / Your phone | First row is Pair a computer or Link a phone when unpaired. Otherwise show device name, connection and pending count. Keep QR, paste, matching digits and approval in the pairing flow. Put connection order in a picker. Reveal address entry, background permission and retry in troubleshooting. Separate Unpair. |
| This phone / Texts / Android | Show “Set up texting” if skipped. Otherwise show default SMS or companion mode and actionable missing permissions first. Fold prior-app guidance, RCS handover, MMS send/download history, retry, report and stored counts under diagnostics. Keep number verification in Profile. |
| Google Messages and Ghost Keyboard | One Google Messages detail with connection state and the appropriate phone, helper, QR, keep-running or unpair action. Link to its alert preferences. Ghost Keyboard gets a single code-sharing switch with availability, recipient and explanation. |
| Connections / each network | Signed-in and in-progress services first. Open “Add a chat app” for the rest, distinguishing official integrations, plugins and unavailable services. Reuse one detail for the plugin link and the account link. Preserve download progress, retry, sign-in continuation, server sync versus visibility, sign-out and plugin removal consequences. |

### 8. Routes & VPN

Replace the repeated route chips and rows with one short connection line and one row per transport. Keep the master control's actual scope explicit. Distinguish an enabled route from a ready one. If a row has both details and a quick switch, make the two targets independently focusable and labelled. An unconfigured route gets Setup instead.

| Detail | Proposed treatment |
| --- | --- |
| Relay server | Lead with current server, automatic fastest selection and measured latency. Keep manual servers, passphrase, fallback limits, cross-relay warnings and restore action together. Put title-bar visibility last. |
| Direct / Local network / SMS / LoRa | Direct shows links, helpers and failure state. LAN shows found and connected counts. SMS shows eligibility or the blocking reason. LoRa leads with board selection and connection state. Keep individual route pages addressable. |
| Checking the relay / People you can reach / Lately | Group under **Diagnostics**. Show last check and outstanding issues first, searchable people with test and invite actions, and recent activity with per-conversation route history. Elevate an actual problem to the parent. |
| VPN | Show “Uplink only” next to connection state. Keep the switch, selected exit and monthly meter together. Expand to compare exit latency and capacity. Retain signing wallet, purchase confirmation and errors. If unavailable, keep the explanation reachable via old links. Hide an empty parent. |
| Host Relay | One row for setup or live status. Keep the existing wizard. On a running host, lead with reachability, traffic and storage, then circles, limits and activity. Keep setup costs, offers, passphrase and save/undo semantics intact. |

### 9. General

| Detail | Proposed treatment |
| --- | --- |
| Language | Show the current language in its own name. Pin Automatic with the resolved language above a searchable list. Keep the language glyph and the old Appearance search path. |
| Keyboard shortcuts | Pair action names with existing keycaps. Filter by action or binding. Preserve Calls, Go to, Conversations and Writing, recorder, conflict feedback, remove, reset and Push to talk. Keep the direct keyboard command. |
| Kept on this computer | Show conversation count, disk use and a clearly scoped local-clear action. Summarize what stays on the phone before confirmation. |
| Updates / About | One version and update line with Check, Download, Install or Retry as appropriate. Keep automatic updates and platform-specific install guidance. Put What's new, Help, policies, terms, message handling and licences below. On web, keep storage, risk, single-tab and feature limits accessible in labelled details. |
| Developer | When unlocked, show one Developer entry. Keep mode, navigation style, development plugins, reports and newest-first log here. Use compact copy/share actions and separate Clear. Keep the existing version gesture and store exclusions. |
| API / E2E & Unit Tests | Two distinct Developer rows. API keeps local and relay sections, recent calls, method parameters, results and confirmations. Tests retains segmented run bars, CI refresh, area → file → results and failed/skipped groups. Keep both directly searchable when available. |

## Plugins

Open [Plugins](../lib/ui/market/marketplace_screen.dart) directly on Discover, with Added and, when relevant, Updates as sibling views. One search field filters the selected view. Keep sync across devices and its warnings with Added. A listing explains permissions before activation. An enabled plugin page starts with its mark, name and switch, followed by its actual settings. Avoid repeating its sales description. Disabling must explain any side effects and return to a valid page.

| Page | Change |
| --- | --- |
| Codes | Use one fictional code notification to demonstrate marking as read and sender identification. Link separately to the alert's copy button. |
| Kinds of text | Put strictness above category rows. Let each row open its own words and show the count. Keep network scope and priority below. |
| Spam filter | Show Relaxed / Balanced / Strict / Strictest in one segmented control. Stack it under Strictness on small screens. Keep mute distinct from mark as read. Fold individual signs, allowances, custom word and sender lists, learning and scope into labelled groups. |
| Quiet hours | Show the existing fixed 10 pm–7 am window as a time band, with strangers/everyone scope and exceptions. Keep always-silenced categories separate. |
| Human check | Group network switches with the group-chat choice. Show exemptions and the challenge preview, then a count linking to held messages. |
| Link previews, Replies, Translate | Previews gets a sample link and a per-site scope explanation. Replies gets an example suggestion and separate follow-up and local-model switches. Translate pairs source and target language lists with installed state, automatic translation and Wi-Fi downloads. |
| Scribe, Voice changer | Keep Scribe's automatic transcription choice beside recording context. Divide Voice changer into Calls and Voice messages, showing which processing sends audio out, with samples, pause, cleanup and key controls as supported. |
| Game activity, Music activity | Use the same audience choices for friends and circles. Keep game inclusion and exclusion lists on Game activity only. |
| Claude, Discord cloner | Claude leads with where tasks run, then model and limits, permissions, task history and local cleanup. Keep the credentials editor separate. Discord cloner opens its existing import flow, labelled distinctly from Discord chat sign-in. |
| Network plugins and external packs | Keep direct plugin pages linked to the same account detail as Connections. Use marks, labelled switches, compact choice pickers and counted list editors for declared pack settings. Preserve custom plugin content. Wallet has a single home in Profile. Plugins with only explanatory notes or in-call actions stay in Added without empty preferences pages. |
| Submit, My submissions, In development, Review queue | Put author links and build docs under “Make a plugin”. Group the submission form into package check, listing, screenshots and review, preserving drafts. Show changes requested first in My submissions. Link development errors to the existing development tools. Keep the reviewer queue and decision details role-gated. |

## Settings reached from a conversation or circle

Keep the current chat or circle name visible. These pages share row styles with Settings and stay inside their own context.

- **Conversation and group.** Put Mute, Pin and Archive first. Use a compact “This chat” appearance preview with a reset to global defaults. Group friendship, encryption, safety number and block controls together. Show export separately. In groups, use a member count to open management, keep Leave separate and label a rename “Everyone” or “Only you” according to the underlying group type.
- **Standalone space.** Put description, invite and export together. Group people, banned users, role order and new-member defaults. Give Automod its own detail. Keep owner-only actions separate and explain read-only states.

Reduce [Circle settings](../lib/ui/circles/circle_settings.dart) from nine possible entries to six for an owner with all features. Build each destination from its permitted parts. For example, a person with invite-only permission lands directly on Invites and never sees Welcome controls.

| Order | Destination | Content |
| --- | --- | --- |
| 1 | Overview · `layoutGrid` | One banner, icon and name preview. Edit picture, colour and icon in place. Keep key renewal visible when applicable. Move Paid here as “Pricing”, with reading, posting, free exceptions and collection details. |
| 2 | Members & roles · `users` | Two views. Search members and banned accounts. Open a member for roles, admin, removal or ban. Show ordered roles with holder counts, reorder actions and a clear everyone default. Retain Display, Permissions and Members in the role editor. |
| 3 | Spaces · `listTree` | Group by heading with type, lock state and reorder controls. Space detail starts with name, kind and grouping. Show call, chat, web and permission overrides only when applicable. Label inherited versus explicit choices. |
| 4 | Invites & welcome · `doorOpen` | Invites has one link, copy/share actions, QR disclosure and invite word. Welcome has the landing space, greeting preview, system space and read-only destinations. Keep unsaved edits safe across views. |
| 5 | Moderation · `shield` | Held-for-review count first. Keep level, category overrides, words, names and optional model review under Automod. Make the affected scope clear. |
| 6 | Plugins · `puzzle` | Label “For everyone in this circle”. Show enabled plugins first, with Soundboard, recording destination and Notion connection details beside their owner. Keep personal settings out of the circle-wide switch. |

Keep Leave and Delete at the foot, separate from navigation. Preserve the circle's 720 logical pixel layout breakpoint, membership checks, iOS restrictions and QR deep links.

## Shared layout and interaction

Use the [Graphite settings colours](../lib/kit/settings_css.dart) for the default dark desktop look. Match the rail, sidebar and detail pane to the surrounding workspace. The reference colours are `#090909`, `#101010` and `#151515`. Use the app's palette for light mode and other presets. Reserve colour for service marks, presence, unread status and controls where colour is the actual choice.

**Sidebar selection and hover** apply to settings, search results and enabled plugins. Keep **4 logical pixels of empty space** between adjacent row backgrounds. A selected row has a solid graphite fill (`#28282A`), brighter icon and semibold label, with no leading stripe. Keep keyboard focus visible independently.

On pointer entry, spread a slightly darker fill (`#212123`) from the entry point to the edges of the hovered row. Use a shallow wave that settles into the rounded corners over 310 ms, or 400 ms for Playful. Fade out over 140 ms on exit. Clip the fill to the row, keep text and icons still, and leave the selected row solid. With motion off or reduced, apply the hover colour immediately. Touch uses press feedback.

| Element | Proposed sizing and behavior in logical pixels |
| --- | --- |
| Frame | At 640 and up, use the existing resizable split view. Keep the 62-wide rail with workspace folder. Aim for a 248–320 sidebar, narrowing to 224 with a 54 rail in tight splits. The detail header spans its pane and includes the sidebar toggle or a Back action on deeper pages. Keep the content column at most 750 wide. Below 640, push one page with Back. Restore scroll position, search text and focus. |
| Density | Use 37-high desktop sidebar rows with 7-radius corners and a 4 gap. Give the identity row 53. Aim for 44-high detail rows, at least 48 on touch. Use 16 phone / 20–26 desktop insets, 16–20 between groups and a faint hairline between adjacent detail rows. Reserve inset surfaces for previews and controls. Grow for wrapping, touch and larger fonts. |
| Hierarchy | Use the app's system face. Start with a 21 settings title, 16 detail title in a 56-high header, 14 labels, 12–13 supporting text and tracked 11 uppercase group captions. Put long explanations in named disclosures. Keep consent, cost, audience and irreversible effects visible at the action. |
| Icons and controls | Use one bare 17–18 outline per navigation row. In details, use glyphs for distinct objects and actions. Skip repeated icons on adjacent switches. Use compact charcoal segments with a lighter selected segment and monochrome switches. Chevron means navigation, check means selection, switch means a persistent binary choice. Label external OS actions. |
| Reflow | If a value crowds a label, stack the control. Keep full names available. Mirror directional glyphs in RTL. Support keyboard, switch semantics, visible focus, screen readers and reduced motion. Keep one large touch target for ordinary toggles. Never nest a switch in another interactive target. |

**Build only three custom compositions first** — the shared chat preview, the notification sample and the microphone strip. Reuse Glacier switches, segmented controls, sliders, keycaps, pickers and the existing usage meter. Pilot the UI with the [settings kit](../lib/kit/settings_kit.dart) scoped to Settings so shared rows elsewhere keep their current measurements until reviewed.

## Search, navigation and rollout

1. **Map the destinations first.** Keep all original IDs, preference keys and availability checks. Apply the new grouping after gathering sources. The ID `phone` is a folded page on Android and “Your phone” on desktop. Resolve by platform first. Separate sidebar ownership from the immediate parent for deeper links. Preserve the last section on return and open Profile on a fresh wide launch. Surface pairing problems on Devices. Keep the Settings ring, shortcuts, command palette, help links and in-app prompts consistent.
2. **Make every moved control findable.** [Search](../lib/ui/settings.dart) currently returns section matches ahead of row matches. Rank exact labels and prefixes above hints and summaries. Show the new parent path. Keep translated aliases for old names and terms like “styles”, “Computers”, “Tor” and “RCS”. Deduplicate by destination, retain disabled-plugin discovery and skip unsupported features. Use `PaneFindable` and stable target IDs for custom or collapsed rows. Open the right detail, expand the group, scroll and focus it.
3. **Ship and measure the compact rows before rebuilding the complex pages.** Start with Appearance, Messages and Notifications. Then consolidate account, security, devices and routes. Treat Plugins and Circle administration as separate passes. Preserve the existing [store exclusions](../lib/store_build.dart), browser limitations, plugin states, developer gates and server permissions on every entry path.
4. **Verify with tasks.** At 390 × 844 and default text size, aim to show all nine main rows above the fold. Theme, previews, microphone choice and device pairing should each be visible on opening the relevant page. Search “read receipts”, “keyboard codes”, “styles”, “Confetti” and a network plugin name. Each should reach its setting once. Test phone, paired and standalone desktop, browser, store build, 320-wide, split view, 150% text, RTL, light/dark and a non-default look. Compare task completion and mis-taps with the existing UI, especially Wallet and Shortcuts, which each move a level deeper.

For desktop interaction checks, select Voice & video and hover Appearance. The gap should remain visible through the entire fill. Cross several rows quickly, move across an icon and label, then leave the sidebar. Check that no row keeps its hover colour and that the selected row stays distinct. Repeat with reduced motion and keyboard navigation.

Update the [settings tests](../test/settings_test.dart), [plugin navigation tests](../test/plugin_settings_pages_test.dart), [route tests](../test/routes_page_test.dart) and [desktop captures](../test/desk_screens_test.dart) with the approved structure. Add route round-trip coverage before retiring any old layout assertions.
