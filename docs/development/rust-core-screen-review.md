# Rust core review of screen and adapter decisions

This pass covers the 22 remaining adapter files, their related network card adapter and all 409 Dart files in `lib/ui`. The table records why each file still has Dart branches. The counts include `if`, `for`, `while`, `switch`, `??`, `&&` and `||` in the source, including comments and widget collections. They can include several tokens for a single widget.

Screens pass facts to the core and draw its answers. Flutter owns the active widget and controller handles, the platform calls, user-facing text, layout and animation. Decisions about what to do with device results belong in the core.

## Device adapters

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/circles/circles.dart` | 193 | Owns the running session, change listeners, route and room handles, storage futures and patch application. Rust computes permissions, moderation, loading transitions and move results. |
| `lib/net/p2p/node_ffi_io.dart` | 169 | Owns the native library, pointers, port batches, buffer clearing, pending futures and frame controller lifetimes. Reentrant callbacks must check the current handles before using them. |
| `lib/market/market_state.dart` | 100 | Owns in-flight futures, file handles, installer references and widget listeners. Maps the core’s catalog and draft plans back to local objects. |
| `lib/api/methods.dart` | 56 | Dispatches platform calls, supplies plugin and SMS handles, and adapts method records and errors. |
| `lib/net/p2p/p2p.dart` | 53 | Connects the switchboard, key store, node, stream subscriptions and startup callbacks to the direct state supplied by Rust. |
| `lib/circles/claude.dart` | 77 | Holds keychain and HTTP handles, streams replies, supplies translated prompts and dispatches assistant actions ordered by Rust. |
| `lib/circles/circle.dart` | 69 | Adapts immutable manifests, members, nullable overrides and cached indexes. It maps typed permissions and equality into Dart models. |
| `lib/circles/claude_fix.dart` | 73 | Owns file and process handles, cancellation, desktop tool execution and message wording for the Rust fix driver. |
| `lib/circles/blends.dart` | 57 | Observes the typed roster, offer and speaker snapshots, resolves running room handles and forwards transport requests. |
| `lib/circles/relay_offers.dart` | 50 | Observes local and remote host settings, schedules Rust deadlines and applies grant and limit changes through platform hosts. |
| `lib/vpn/vpn.dart` | 67 | Adapts the device tunnel, wallet callbacks, vault, HTTP transport and localized error text. Pending callbacks belong to their original account and controller. |
| `lib/web/browser_web.dart` | 59 | Checks browser capabilities before the core can open and manages JavaScript promises, lock handles, IndexedDB transactions and nonextractable WebCrypto keys. |
| `lib/circles/sms_space.dart` | 52 | Observes Android SMS threads, maps messages to the core and delivers requested actions to live room and phone handles. |
| `lib/games/game_activity.dart` | 45 | Owns the native game and music sensors, listener lifetimes, wall clock, display words and presence callbacks. |
| `lib/circles/live_chat.dart` | 33 | Reads bounded snapshots from the live room, attaches voice and member handles and dispatches Rust-selected chat actions. |
| `lib/mcp_images/mcp.dart` | 27 | Sends and drains bounded HTTP streams, dispatches the requested tool calls and manages Flutter image buffers, codecs and PNG conversion. |
| `lib/market/market_models.dart` | 36 | Adapts JSON fields to the plugin kit and Dart view types, and labels report reasons. |
| `lib/market/market_api.dart` | 31 | Runs the supplied HTTP transport and identity callbacks, enforces streaming byte limits and presents localized failures. |
| `lib/circles/circles_host.dart` | 25 | Forwards route requests, room subscription callbacks and completions, keeping live voice handles on the device. |
| `lib/circles/blend.dart` | 56 | Adapts blend records, key snapshots, expiry and capacity values and change notifications for Flutter consumers. |
| `lib/mcp_images/codex.dart` | 16 | Probes installed binaries, opens the process, connects line streams to pending replies and hands login URLs to the platform. |
| `lib/api/remote.dart` | 33 | Attaches and closes relay streams, obtains credentials and forwards matching API responses. |
| `lib/net/p2p/card.dart` | 17 | Converts card snapshots to host bytes and objects, exposes test observations and implements Dart value equality. |

## Account screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/account/account_screens.dart` | 284 | Hosts account forms, the OS credential prompts and navigation. It renders Rust entry steps, device dates and device order in the current language. |
| `lib/ui/account/app_lock_ui.dart` | 224 | Owns focus, PIN editing, platform verification prompts, timers and localized errors. The lock state, allowed steps and countdown refresh come from Rust. |
| `lib/ui/account/computers.dart` | 70 | Opens platform pairing and clipboard UI and renders connection choices. Rust supplies mode availability, polling interval, host and elapsed time. |
| `lib/ui/account/desk_setup.dart` | 35 | Owns the window, close and sign-in callbacks, scroll restoration and labels. The core selects visited steps, connected services and outstanding choices. |
| `lib/ui/account/desk_setup_steps.dart` | 27 | Renders setup choices and platform permission links from core indexes. Column counts depend on measured width and font scale. |
| `lib/ui/account/encryption.dart` | 11 | Hosts the confirmation dialogs chosen by the key exchange state and formats groups of digits for reading aloud. |
| `lib/ui/account/entry_flow.dart` | 11 | Presents and dismisses the entry screens and returns the chosen route. |
| `lib/ui/account/handover_screens.dart` | 86 | Runs the native handover prompts and draws their progress, confirmations and recovery words from core state. |
| `lib/ui/account/post_quantum.dart` | 18 | Displays device capability text and confirmation dialogs and forwards the chosen setting to the account model. |
| `lib/ui/account/safety_number_ui.dart` | 16 | Displays the digit groups and QR image, launches the camera and shows the result of the core comparison. |
| `lib/ui/account/secure_reminder.dart` | 5 | Forwards the device clock and app state to Rust and schedules the resulting reminder on the device. |
| `lib/ui/account/security_page.dart` | 19 | Binds switch and navigation callbacks and draws the protection summary and shield from core results. |
| `lib/ui/account/setup.dart` | 44 | Forwards Android lifecycle and permission results to Rust, opens the requested system screen and displays the matching instructions. |
| `lib/ui/account/sign_up_from.dart` | 40 | Runs the device network and profile callbacks, guards context lifetime, and enforces sizes, waits and retries from Rust. |
| `lib/ui/account/start_over_screens.dart` | 84 | Displays recovery steps and confirmation words, hosts device prompts and routes the results to the account model. |
| `lib/ui/account/verification_code.dart` | 13 | Renders one-time code fields and maps cursor, selection, keyboard and tap coordinates onto digit boxes. |

## Assistant screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/assistant/assistant_tasks.dart` | 65 | Renders task lanes, prompts and reply previews chosen by the core in board and timeline layouts. |
| `lib/ui/assistant/claude_settings.dart` | 49 | Renders assistant account controls and connects core-checked fields to the keychain and folder picker. |
| `lib/ui/assistant/claude_ui.dart` | 62 | Presents assistant access and repository controls and dispatches local keychain and desktop actions. |
| `lib/ui/assistant/local_picker.dart` | 11 | Displays local model installation status, progress and the selected download or cancellation controls. |
| `lib/ui/assistant/mcp_image_panel.dart` | 58 | Binds provider and account forms to the core’s connection checks and keeps temporary image files. |

## Calls screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/calls/call_float.dart` | 92 | Holds live WebRTC streams, surface listeners and overlays, applies pointer movement and keeps the video layer inside the window. |
| `lib/ui/calls/call_layouts.dart` | 184 | Measures available tiles and lays out participant widgets, animations and active video surfaces using the layout supplied by Rust. |
| `lib/ui/calls/call_mini.dart` | 22 | Draws and positions the compact call window and connects its buttons to the current session. |
| `lib/ui/calls/call_moved_note.dart` | 7 | Renders the call transfer notice and dispatches its dismissal. |
| `lib/ui/calls/call_pip.dart` | 24 | Passes the measured picture aspect and live media controls to the Android picture-in-picture channel, suppressing duplicate platform calls. |
| `lib/ui/calls/call_sign.dart` | 18 | Animates and paints the call sign from its current tracks and theme. |
| `lib/ui/calls/hangout_screen.dart` | 872 | Owns room listeners, scroll positions, focus, message render caches, localized menus, media pickers, dialogs and composer widgets. The room and action plans determine available actions. |
| `lib/ui/calls/headset_line.dart` | 21 | Polls the active audio device at the requested interval and handles microphone switching and stale platform callbacks. |
| `lib/ui/calls/loud.dart` | 21 | Converts press and drag positions to overlay hit areas and animates the preview using the core effect and duration. |
| `lib/ui/calls/recording_float.dart` | 129 | Draws a live timeline, waveforms, track handles, transport and playback cursors from recorder snapshots, keeping native audio and route callbacks attached. |
| `lib/ui/calls/recording_mixer.dart` | 41 | Animates decibel meters, held peaks, faders and track controls and forwards mixer gestures. |
| `lib/ui/calls/recording_ui.dart` | 78 | Displays recording controls, consent wording and transcripts and invokes platform save, clipboard, sharing and playback operations. |
| `lib/ui/calls/remote_call_ui.dart` | 23 | Hosts a control drawer for another device, renders its live state and forwards taps and slider changes. |
| `lib/ui/calls/screen_share.dart` | 151 | Manages platform capture sources, permission dialogs and full-screen windows and mounts the screen selected by Rust. |
| `lib/ui/calls/soundboard_screen.dart` | 41 | Opens the file chooser, renders the pad grid and triggers the audio player. |
| `lib/ui/calls/space_voice.dart` | 44 | Opens the attachment player, tracks the current playback handle and draws the waveform and seek controls. |
| `lib/ui/calls/tile_grid.dart` | 14 | Adapts Flutter constraints and measured stream shapes to tile rectangles. |
| `lib/ui/calls/video.dart` | 23 | Displays an attachment thumbnail, loading state and player transition. |
| `lib/ui/calls/video_engine.dart` | 87 | Adapts each player backend, decoder callbacks, subtitles and disposal to the playback plan. |
| `lib/ui/calls/video_screen.dart` | 181 | Owns controls, focus and gestures for a live player and manages window transitions, progress and OS media surfaces. |
| `lib/ui/calls/video_tracks.dart` | 34 | Converts player track objects to core records, enumerates local subtitle files and renders localized track names. |
| `lib/ui/calls/voice.dart` | 76 | Samples microphone levels and the stopwatch, owns the audio player and paints recording and playback waveforms. |
| `lib/ui/calls/voice_changer_ui.dart` | 26 | Hosts voice selection and credential fields and presents progress and device errors. |
| `lib/ui/calls/voice_pane.dart` | 59 | Enumerates actual audio and video devices and draws settings, choices and feedback for the reported capabilities. |
| `lib/ui/calls/voice_screen.dart` | 328 | Owns WebRTC renderer claims and transfers, route and media listeners, participant controls, keyboard interaction and speaking animations. |
| `lib/ui/calls/voice_strands.dart` | 15 | Paints animated links between the measured positions of speakers. |
| `lib/ui/calls/watched.dart` | 14 | Subscribes to Flutter listenables and avoids rebuilding widgets while their selected display data is unchanged. |
| `lib/ui/calls/whispers.dart` | 23 | Handles press and hold gestures on avatars, haptic feedback and the private microphone cue. |

## Chat screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/chat/activity_card.dart` | 11 | Paints playback progress and arms or cancels the widget timer at the interval supplied by the core. |
| `lib/ui/chat/both_here.dart` | 10 | Draws the two presence lights and their animation. |
| `lib/ui/chat/chat_brackets.dart` | 16 | Paints section brackets and tests pointer coordinates against their screen rectangles. |
| `lib/ui/chat/chat_rail.dart` | 411 | Owns scrolling, gesture recognition, animation controllers, paint caches and the hit map. Rust returns tick authors, density, excerpts, saved sections and eligible folds. |
| `lib/ui/chat/chat_rail_topics.dart` | 15 | Builds the topic list and fold controls from supplied sections, with localized singular and plural wording. |
| `lib/ui/chat/chat_rows.dart` | 299 | Measures variable row heights, preserves the viewport through insertions, and manages render objects, animations, scroll anchors and text selection. |
| `lib/ui/chat/chat_settings.dart` | 102 | Owns navigation, listening to the conversation, editing controls, native prompts and menu labels. Rust supplies invite candidates and friend and privacy visibility. |
| `lib/ui/chat/chat_spine.dart` | 59 | Converts pointer coordinates into row offsets, spaces thumbnails to fit, and animates the scroll bar. Rust counts activity and supplies the history delay. |
| `lib/ui/chat/chat_text_file.dart` | 66 | Hosts platform file reads, preview widgets, async resource ownership and caching. The core determines type, read limits, preview eligibility and byte boundaries. |
| `lib/ui/chat/compose.dart` | 62 | Owns the contact lookup futures and input focus. It draws the core recipient and lookup plan and drops replies to stale searches. |
| `lib/ui/chat/composer_box.dart` | 92 | Measures typing controls, lays out the field, hosts text selection, and dispatches keyboard, paste and pointer actions. |
| `lib/ui/chat/composer_effects.dart` | 68 | Animates installed typing effects and controls GPU layers. The core selects effects in registration order. Flutter supplies motion settings and field geometry. |
| `lib/ui/chat/conversations.dart` | 686 | Listens to the app, chat, voice and account models and dispatches taps and menus. Flutter builds and animates rows and formats accessible text from core list, badge and preview results. |
| `lib/ui/chat/day_chapter.dart` | 34 | Supplies the local calendar boundaries, then draws the quarter-hour activity returned by Rust with smoothed heights and a localized heading. |
| `lib/ui/chat/emoji_picker.dart` | 39 | Loads emoji assets, hosts text input, scrolls groups, and paints results for the core search query. |
| `lib/ui/chat/emoji_suggestions.dart` | 32 | Owns keyboard events, focus and the current editor selection. The core checks the shortcode range and returns replacement text and cursor offset. |
| `lib/ui/chat/flat_line.dart` | 36 | Draws author, avatar and message at the spacing and type size for the theme. The core identifies a gap between turns. |
| `lib/ui/chat/followed_topics.dart` | 136 | Reads the selected sources for the view and paints the comparisons, highlighting and controls using core result and draft indexes. |
| `lib/ui/chat/jump_to_latest.dart` | 94 | Tracks scroll position across view and width changes, listens for drags and controls arrow animation. The core computes the unread badge for the current cursor. |
| `lib/ui/chat/link_cards.dart` | 21 | Looks up installed link providers and builds cards from core link decisions. |
| `lib/ui/chat/markdown_field.dart` | 23 | Maps the ordered UTF-16 segments from Rust to Flutter text styles, IME underlines and selection controls. |
| `lib/ui/chat/media_menu.dart` | 22 | Dispatches native file open, preview and copy requests using the attachment route chosen by Rust. |
| `lib/ui/chat/mention_field.dart` | 27 | Owns the text controller, selection and suggestion popup and applies edits from the core. |
| `lib/ui/chat/merged_chat_ui.dart` | 36 | Presents native route and candidate indexes, opens a preview and submits the chosen link or unlink action. |
| `lib/ui/chat/message_banner.dart` | 11 | Owns the overlay and its animation and cancels dismissal callbacks when the visible notice changes. |
| `lib/ui/chat/message_card_view.dart` | 18 | Draws the fields, links, buttons and localized placeholders supplied on the message card. |
| `lib/ui/chat/message_hover_bar.dart` | 67 | Implements hover and focus events, delayed appearance, positioning and painting of the available actions. |
| `lib/ui/chat/message_line.dart` | 22 | Lays out mentions, status, time and reactions and supplies the compact wording used by accessibility services. |
| `lib/ui/chat/message_popover.dart` | 19 | Positions the popover against the message and keyboard and separates destructive rows visually. Animation and focus live on the widget. |
| `lib/ui/chat/notes_screen.dart` | 25 | Hooks the native document and editor to the page selected by Rust. Flutter owns editor actions and translations. |
| `lib/ui/chat/paste_images.dart` | 30 | Tracks which live field owns clipboard focus and forwards platform paste callbacks to that field. |
| `lib/ui/chat/picture_overlay.dart` | 71 | Hosts the zoom surface, native download, clipboard, memory and file handles. Rust recognizes the header, suffix and MIME type. |
| `lib/ui/chat/poll_card.dart` | 51 | Draws and animates voters and options from the vote tally. Rust selects the leading count and whether the question is ready. |
| `lib/ui/chat/poof.dart` | 25 | Captures the rendered layer and owns the particle animation and disposal of graphics resources. |
| `lib/ui/chat/reaction_stickers.dart` | 46 | Positions and animates reactions and hover names. Totals and message reaction groups come from Rust. |
| `lib/ui/chat/received_file_ui.dart` | 12 | Uses the native file opener and localized error messages with a core-supplied file label. |
| `lib/ui/chat/report_sheet.dart` | 45 | Hosts report and block dialogs, controlled text fields and asynchronous results. Rust selects messages, ordering, report context and reviewer keys. |
| `lib/ui/chat/schedule_ui.dart` | 35 | Opens the local date picker and draws clock controls and translated labels from the core day and picker choices. |
| `lib/ui/chat/skeleton.dart` | 7 | Draws placeholder bars using the current dimensions and text styles. |
| `lib/ui/chat/snooze_ui.dart` | 12 | Displays snooze choices and uses scroll and frame handles to reveal a message, with retry limits and delays from Rust. |
| `lib/ui/chat/sticker_picker.dart` | 23 | Hosts picker tabs and renders the selected pack and sticker previews using the native selection index. |
| `lib/ui/chat/swipe_actions.dart` | 31 | Tracks gesture distance, direction, accessibility focus and animation of the supplied actions. |
| `lib/ui/chat/synced_draft.dart` | 25 | Owns a field listener and the timer for the draft action and delay supplied by Rust. |
| `lib/ui/chat/text_attachment.dart` | 30 | Opens an attachment and shows a localized label. The safe file name and recognized suffix come from the core. |
| `lib/ui/chat/text_select_gestures.dart` | 7 | Adapts pointer and selection events to Flutter text controls. |
| `lib/ui/chat/thread.dart` | 921 | Owns the widget tree, composer and scroll state, media and plugin callbacks, message handles, notifications and transient selection. Rust prepares row actions, attachment ownership, counts and report context. |
| `lib/ui/chat/thread_aside.dart` | 27 | Lays out a side thread with reply controls, avatars and compact labels using core age buckets. |
| `lib/ui/chat/translated_card.dart` | 29 | Hosts the installed translator and text selection controls and presents the core translation state and original or translated text. |

## Circles screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/circles/access_commands.dart` | 13 | Maps the core’s available role actions to command labels, icons and menu callbacks. |
| `lib/ui/circles/access_menu.dart` | 39 | Displays roles selected by the core, previews access effects and forwards confirmed actions. |
| `lib/ui/circles/alpha_invite.dart` | 26 | Renders the core’s chosen circle label and handles invite navigation and dismissal. |
| `lib/ui/circles/arrange_spaces.dart` | 17 | Handles drag targets, animations and focus for ordered space rows. |
| `lib/ui/circles/blend_invite.dart` | 96 | Renders invite expiry and delivery status, copy and QR controls and pending-action feedback. |
| `lib/ui/circles/blend_ui.dart` | 121 | Renders tag and membership rows, signer selection and admission dialogs for the core’s blend choices. |
| `lib/ui/circles/circle_device.dart` | 1 | Reads the host platform and file, SMS and payment capabilities used by the screens. |
| `lib/ui/circles/circle_dock.dart` | 5 | Supplies navigation icons, labels and callbacks for the circle’s dock. |
| `lib/ui/circles/circle_drag.dart` | 12 | Converts pointer coordinates into drag feedback, drop indicators and scrolling. |
| `lib/ui/circles/circle_face.dart` | 50 | Loads cached artwork, decodes pictures and paints the circle fallback mark. |
| `lib/ui/circles/circle_invite.dart` | 3 | Shows the invite, sharing and copy controls and forwards the chosen target. |
| `lib/ui/circles/circle_invite_card.dart` | 73 | Renders a core-selected invite banner with join or dismiss callbacks. |
| `lib/ui/circles/circle_list.dart` | 135 | Lays out folded headings, space rows and activity marks and forwards drag coordinates to the core’s placement callbacks. |
| `lib/ui/circles/circle_paid.dart` | 156 | Presents prices after core validation, shows wallet responses and forwards confirmed requests. |
| `lib/ui/circles/circle_pass_ui.dart` | 85 | Attaches the composer and billing labels to pass updates and runs a timer at the core’s chosen interval. |
| `lib/ui/circles/circle_picture.dart` | 68 | Invokes the image picker and cropper and uploads files using the core’s size and timeout settings. |
| `lib/ui/circles/circle_relays_ui.dart` | 35 | Draws host offers, bandwidth labels and controls, then invokes the selected local or remote host operation. |
| `lib/ui/circles/circle_screen.dart` | 86 | Connects the selected room to navigation, call controls, settings menus and the chat surface. |
| `lib/ui/circles/circle_settings.dart` | 300 | Maps the core’s sections, permissions, plug-ins and member rows to editors, confirmation sheets and translated labels. |
| `lib/ui/circles/circle_view.dart` | 19 | Adapts core view records to observable Flutter rows with channel and person handles. |
| `lib/ui/circles/circle_welcome.dart` | 39 | Renders welcome settings and forwards core-checked text to the circle controller. |
| `lib/ui/circles/live_chat_card.dart` | 117 | Paints excerpts and voice meters, observes room handles and refreshes the display on the core’s schedule. |
| `lib/ui/circles/local_relay_switch.dart` | 24 | Binds the host’s current selection and pending operation to an accessible switch. |
| `lib/ui/circles/members_drawer.dart` | 99 | Draws grouped member rows, badges, status text, folded headers and voice activity indicators. |
| `lib/ui/circles/new_circle.dart` | 87 | Keeps draft fields, image picker results and checked rows, then creates a circle or space from the core’s plan. |
| `lib/ui/circles/perm_toggle.dart` | 13 | Handles keyboard focus, arrow navigation and painting of the three permission choices. |
| `lib/ui/circles/role_matrix.dart` | 69 | Measures visible columns, paginates the matrix and binds the core’s permissions to controls and review dialogs. |

## Command palette screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/command_palette/command_filters.dart` | 120 | Draws filters and keyboard suggestions and binds core matches to the app’s search fields. |
| `lib/ui/command_palette/command_palette.dart` | 109 | Connects command callbacks to the focused chat, contacts permission, keyboard and current routes. |
| `lib/ui/command_palette/command_preview.dart` | 260 | Draws highlighted results and preview panels and keeps scroll, focus and keyboard handles. |
| `lib/ui/command_palette/command_results.dart` | 97 | Maps ranked rows to destinations and handlers for opening people, files and messages. |
| `lib/ui/command_palette/command_tasks.dart` | 91 | Owns search subscriptions, pending contact and message lookups and callbacks for palette updates. |

## Common screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/common/agent_badge.dart` | 19 | Draws the delegation status and takes the selected actions to a profile panel or revocation handler. |
| `lib/ui/common/app_scale.dart` | 2 | Applies interface scale to Flutter media queries and inherited layout. |
| `lib/ui/common/assistant_badge.dart` | 4 | Draws the assistant mark at the size and contrast requested by the surrounding widget. |
| `lib/ui/common/avatar.dart` | 47 | Holds photo requests, image cache and platform file or contact lookups and paints the avatar, presence and badges. |
| `lib/ui/common/boned.dart` | 128 | Walks the Flutter render tree, measures visible geometry and paints clipped loading placeholders. |
| `lib/ui/common/buttons.dart` | 20 | Handles taps, focus and accessible labels for shared buttons. |
| `lib/ui/common/clipboard.dart` | 5 | Reads and writes the system clipboard and shows localized success or error feedback. |
| `lib/ui/common/common.dart` | 0 | Re-exports shared Flutter views and helpers. |
| `lib/ui/common/dates.dart` | 11 | Reads the local clock and maps the chosen date category to localized weekday, month and clock text. |
| `lib/ui/common/menus.dart` | 152 | Owns mouse and keyboard events, route focus, anchors, overlay sizing, translated labels and callbacks for the selected menu entries. |
| `lib/ui/common/messages.dart` | 22 | Paints unread badges, dividers and message decorations and animates their appearance. |
| `lib/ui/common/navigation.dart` | 3 | Opens Flutter routes, documentation links and toasts and formats errors for display. |
| `lib/ui/common/page.dart` | 43 | Lays out page frames, safe areas, headers, back navigation and scrolling across window sizes. |
| `lib/ui/common/skeleton.dart` | 36 | Drives and paints loading effects with the current theme and motion preferences. |
| `lib/ui/common/slider_track.dart` | 12 | Converts drags and keyboard events to slider callbacks and paints the track. |
| `lib/ui/common/spinner.dart` | 4 | Paints a rotating progress indicator using the current motion preference. |
| `lib/ui/common/swipe_back.dart` | 16 | Tracks edge gestures and animates route progress and cancellation. |
| `lib/ui/common/text_scale.dart` | 4 | Adapts Flutter text scaling and renders the size adjustment slider. |

## Dialup screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/dialup/bevel.dart` | 42 | Resolves theme colors and sprite assets and paints bevels, frames and title bars. |
| `lib/ui/dialup/dialup.dart` | 0 | Re-exports the Dial-Up widgets. |
| `lib/ui/dialup/parts.dart` | 14 | Lays out the retro panels, labels, counts and decorations. |
| `lib/ui/dialup/retro_button.dart` | 20 | Draws sprite-backed button states and handles focus and pointer events. |
| `lib/ui/dialup/send_button.dart` | 5 | Renders the send control and forwards the supplied action. |
| `lib/ui/dialup/title_bar.dart` | 24 | Draws title text and platform window controls and handles dragging and taps. |

## Inbox screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/inbox/connect_apps.dart` | 27 | Maps provider setup steps to native sign-in routes and screen transitions. |
| `lib/ui/inbox/connect_logos.dart` | 9 | Cycles provider artwork while its animation is visible. |
| `lib/ui/inbox/connection_status.dart` | 31 | Draws connection labels and elapsed time and owns the refresh timer and retry callback. |
| `lib/ui/inbox/discord_archive_view.dart` | 60 | Opens archive files and keeps page reads attached to the current channel and scroll position. |
| `lib/ui/inbox/discord_cloner_screen.dart` | 70 | Collects dates and server choices, binds import progress and displays errors and confirmation prompts. |
| `lib/ui/inbox/discord_profile_check.dart` | 37 | Owns the OAuth callback handle, profile prompts and local storage feedback. |
| `lib/ui/inbox/github_settings.dart` | 36 | Hands device codes and token entry to platform login, browser and clipboard callbacks. |
| `lib/ui/inbox/github_suggestion.dart` | 12 | Tracks text selection and focus and presents the core’s GitHub suggestion with account callbacks. |
| `lib/ui/inbox/gm_guide_screen.dart` | 11 | Displays illustrated steps for Google Messages setup. |
| `lib/ui/inbox/gm_web_screen.dart` | 37 | Owns the Android helper and pairing room handles, timer and sign-in widgets. |
| `lib/ui/inbox/group_drawer.dart` | 85 | Draws group details and permission controls and routes member and timer actions to the provider. |
| `lib/ui/inbox/group_members.dart` | 24 | Draws member names, avatars, role controls and profile links. |
| `lib/ui/inbox/inbox_cards.dart` | 47 | Draws supplied card widgets in core order and binds images, work previews and link gestures. |
| `lib/ui/inbox/inbox_link_code.dart` | 34 | Opens the desktop pairing dialog, displays the code and closes the active room. |
| `lib/ui/inbox/inbox_selector.dart` | 32 | Lays out provider tabs and animates the selected tab. |
| `lib/ui/inbox/inbox_signin_code.dart` | 20 | Shows a device code and launches the verification app or browser. |
| `lib/ui/inbox/inbox_signin_google_chat.dart` | 13 | Connects sign-in and cancellation callbacks and draws the account state. |
| `lib/ui/inbox/inbox_signin_helper.dart` | 87 | Owns provider sign-in handles, form fields, clipboard actions and failure wording. |
| `lib/ui/inbox/inbox_signin_matrix.dart` | 26 | Hosts the browser, password and key recovery prompts for Matrix. |
| `lib/ui/inbox/inbox_signin_teams.dart` | 11 | Shows the sign-in code, exposes copy actions and releases listeners on exit. |
| `lib/ui/inbox/inbox_signin_whatsapp.dart` | 29 | Presents QR and phone-number entry and hands off to the native WhatsApp flow. |
| `lib/ui/inbox/inbox_thread.dart` | 55 | Maps core reply windows to message widgets and reports visible scroll position to the network. |
| `lib/ui/inbox/inbox_ui.dart` | 984 | Hosts composer, picker and upload handles, viewport caches and gestures. Maps core message and preview results to provider controls. |
| `lib/ui/inbox/notion_settings.dart` | 20 | Displays Notion account options and connects token and disconnect controls. |
| `lib/ui/inbox/phone_code_window.dart` | 12 | Binds a desktop pairing window to the active provider and displays progress. |
| `lib/ui/inbox/rcs_setup.dart` | 27 | Presents Android messaging setup and opens device settings and permission dialogs. |
| `lib/ui/inbox/sign_in_asks.dart` | 19 | Draws provider questions and returns the entered values. |
| `lib/ui/inbox/sign_in_page.dart` | 10 | Hosts provider-specific sign-in widgets and their entrance transition. |
| `lib/ui/inbox/sign_in_window.dart` | 13 | Handles the desktop sign-in window lifecycle and navigation. |
| `lib/ui/inbox/signal_entry.dart` | 9 | Draws Signal setup choices and opens their corresponding pages. |
| `lib/ui/inbox/sms_space_ui.dart` | 29 | Presents the room picker and links the selected space to the SMS adapter. |
| `lib/ui/inbox/spotify_panel.dart` | 75 | Renders playback state, track position, artwork and player controls, and owns the progress timer. |

## Look screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/look/background_picker.dart` | 53 | Selects and previews local background images and hands chosen files to the platform adapter. |
| `lib/ui/look/cosmetics_picker.dart` | 77 | Draws the ordered wardrobe, shop links and tile controls selected by the core. |
| `lib/ui/look/cosmetics_ui.dart` | 82 | Paints equipped decorations, nameplates and portraits and holds their animation state. |
| `lib/ui/look/crystal_valley.dart` | 6 | Paints the crystal landscape effect with geometry, lighting and movement. |
| `lib/ui/look/custom_css_editor.dart` | 9 | Maintains text selection, previews, error messages and save controls for the core’s CSS parser. |
| `lib/ui/look/custom_theme_editor.dart` | 47 | Paints colors and preview, invokes local file dialogs and reads bounded bytes for the core’s theme decoder. |
| `lib/ui/look/decorative_motion.dart` | 2 | Observes accessibility and animation settings and controls decorative tickers. |
| `lib/ui/look/fx_cache.dart` | 28 | Caches raster effects and releases Flutter image resources. |
| `lib/ui/look/interaction_motion.dart` | 56 | Maps focus and pointer transitions to widget transforms and easing curves. |
| `lib/ui/look/ion_name.dart` | 96 | Renders the ion name effect and manages tickers, visibility and shader resources. |
| `lib/ui/look/logo_pieces.dart` | 38 | Draws the logo’s vector paths and animated pieces. |
| `lib/ui/look/logo_signal.dart` | 30 | Animates the signal mark and its transitions. |
| `lib/ui/look/look_picker.dart` | 11 | Presents the available looks and previews the current selection. |
| `lib/ui/look/name_raster_cache.dart` | 8 | Caches rasterized text for repeated name effects and releases image buffers. |
| `lib/ui/look/picture_light.dart` | 13 | Samples avatar artwork and draws the colored background glow. |
| `lib/ui/look/resource_packs_ui.dart` | 21 | Presents filtered resource packs, download progress, install results and local selection. |
| `lib/ui/look/ripple_avatar.dart` | 51 | Draws the avatar, initials and animated audio-level ripples. |
| `lib/ui/look/shader_cosmetics.dart` | 24 | Loads GPU programs, supplies uniforms and paints cosmetic effects. |
| `lib/ui/look/shader_name.dart` | 26 | Lays out text masks and draws name shaders. |
| `lib/ui/look/theme_picker.dart` | 18 | Presents the theme list, preview and selection controls. |

## Market screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/market/admin_sign_in.dart` | 7 | Owns the password controller and account request, then displays the core’s login result. |
| `lib/ui/market/dev_plugins.dart` | 74 | Owns file, clipboard, link and pack handles. Presents validation findings and consent prompts from core results. |
| `lib/ui/market/market_consent.dart` | 31 | Renders permission changes and returns the user’s approval choice. |
| `lib/ui/market/market_flows.dart` | 66 | Shows consent sheets and binds the core’s permitted update and install results to installer callbacks. |
| `lib/ui/market/market_forms.dart` | 29 | Adapts plugin sections to core records and renders fields, status words, issue lines and sign-in sheets. |
| `lib/ui/market/marketplace_screen.dart` | 62 | Draws core-selected sections and developer counts, holds search focus and owns the refresh timer. |
| `lib/ui/market/my_submissions.dart` | 79 | Binds ordered submission groups to detail pages, screenshot reads and withdrawal confirmations. |
| `lib/ui/market/people_reports_page.dart` | 38 | Obtains device key handles and shows opened report rows and completion acknowledgments. |
| `lib/ui/market/reports_page.dart` | 26 | Renders grouped reports, links the sign-in prompt and displays progress for in-flight resolutions. |
| `lib/ui/market/review_item.dart` | 227 | Renders the selected history, developer note, review differences and screenshots. Holds approval callbacks and rejects stale responses. |
| `lib/ui/market/review_queue.dart` | 60 | Draws core-selected review sections and holds the search input, credential prompt, reviewer subscription and refresh timer. |
| `lib/ui/market/submit_screen.dart` | 222 | Owns field controllers, file and image pickers, in-flight checks and the draft’s screen lifecycle. Renders core validation results. |
| `lib/ui/market/try_pack.dart` | 43 | Collects sample text and presents the kit’s result and the selected section label. |

## Motion screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/motion/fold.dart` | 130 | Measures and clips collapsing children and drives reveal animations. |
| `lib/ui/motion/lifted.dart` | 38 | Manages retained render layers while widgets move between painted positions. |
| `lib/ui/motion/light.dart` | 66 | Paints light sweeps and image transitions and releases the animation listeners. |
| `lib/ui/motion/motion.dart` | 1 | Re-exports motion widgets and timing helpers. |
| `lib/ui/motion/pace.dart` | 10 | Supplies visual durations and easing based on the motion preference. |
| `lib/ui/motion/passage.dart` | 72 | Tracks render boxes and layers shared between outgoing and incoming views. |
| `lib/ui/motion/roll.dart` | 83 | Measures digits and paints number transitions with per-character motion. |
| `lib/ui/motion/settle.dart` | 78 | Animates layout offsets as rows settle after a Flutter layout change. |
| `lib/ui/motion/trace.dart` | 75 | Paints animated progress around the edge of a control. |
| `lib/ui/motion/travel.dart` | 84 | Tracks moving render objects and interpolates their geometry and opacity between views. |

## Name tags screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/name_tags/name_tag_art_cyber.dart` | 65 | Draws cyber-themed plate art and vector ornaments. |
| `lib/ui/name_tags/name_tag_art_fantasy.dart` | 62 | Draws fantasy-themed plate art and vector ornaments. |
| `lib/ui/name_tags/name_tag_art_game.dart` | 15 | Draws game-themed plate art and vector ornaments. |
| `lib/ui/name_tags/name_tag_art_space.dart` | 54 | Draws space-themed plate art and vector ornaments. |
| `lib/ui/name_tags/name_tag_artifacts.dart` | 13 | Paints plate artifacts and the visual details of their edges. |
| `lib/ui/name_tags/name_tag_avatar_frames.dart` | 209 | Draws the selected avatar frame with its gradients, animation and decorative geometry. |
| `lib/ui/name_tags/name_tag_emblems.g.dart` | 0 | Contains generated vector emblem artwork for plate rendering. |
| `lib/ui/name_tags/name_tag_frames.dart` | 11 | Draws frame geometry, textures and highlights around name plates. |
| `lib/ui/name_tags/name_tag_fx.dart` | 30 | Supplies animation, blending and canvas effects for the plate painters. |
| `lib/ui/name_tags/name_tag_galaxy.dart` | 4 | Renders the galaxy plate variant selected by the core. |
| `lib/ui/name_tags/name_tag_inline.dart` | 106 | Lays out and paints inline tags next to text. |
| `lib/ui/name_tags/name_tag_profile_frames.dart` | 126 | Draws profile frames and Orbit plates using core-decoded variants. |
| `lib/ui/name_tags/name_tag_signature.dart` | 113 | Draws signature lettering, ornaments and their effects. |
| `lib/ui/name_tags/name_tags.dart` | 174 | Maps plate styles to Flutter painters, caches the most recently painted variant and measures text. |

## Network screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/network/added_relays_section.dart` | 20 | Displays configured relay rows and opens the edit or removal dialog. |
| `lib/ui/network/circle_fallback_ui.dart` | 4 | Presents the fallback notice and routes taps to the supplied action. |
| `lib/ui/network/community_relays.dart` | 27 | Displays community relay choices, confirmation dialogs and connection feedback. |
| `lib/ui/network/connecting_banner.dart` | 37 | Attaches to the current call and network listenables and schedules banner changes at the deadlines supplied by Rust. |
| `lib/ui/network/hide_from_relay.dart` | 41 | Displays transport options and explanations and forwards changes to connection settings. |
| `lib/ui/network/host_relay.dart` | 183 | Owns the hosting wizard, input controllers, drive discovery, dashboard charts, dialogs and callbacks for applying the hosting plan. |
| `lib/ui/network/host_relay_public.dart` | 14 | Renders the public relay settings and explanatory text. |
| `lib/ui/network/ip_mask.dart` | 13 | Shows the mask status and opens the matching connection controls. |
| `lib/ui/network/network.dart` | 252 | Builds the network settings and diagnostic rows, observes live carriers and runs platform permission and device actions. |
| `lib/ui/network/network_warning.dart` | 3 | Displays the network warning and its recovery action. |
| `lib/ui/network/relay_host_section.dart` | 52 | Renders hosting and port controls and forwards validated entries to the device host. |
| `lib/ui/network/relay_pill.dart` | 100 | Displays relay connection status and menus and positions the popup over the current page. |
| `lib/ui/network/relay_web.dart` | 65 | Projects the core-selected roads and markers and checks label collisions using measured Flutter rectangles. |
| `lib/ui/network/remote_relay_ui.dart` | 13 | Presents remote relay status and confirmation prompts and dispatches device commands. |
| `lib/ui/network/tor_chip.dart` | 22 | Presents the selected Tor status with localized text, icon and settings navigation. |
| `lib/ui/network/uplink_relay_section.dart` | 25 | Displays first-party relay controls, navigation and feedback. |
| `lib/ui/network/vpn_page.dart` | 64 | Draws location and data choices and handles purchase confirmation, progress and device permission dialogs. |
| `lib/ui/network/vpn_pill.dart` | 64 | Presents tunnel status and location menus and connects map taps to the selected server. |
| `lib/ui/network/world_land.dart` | 3 | Holds the land geometry used to paint the relay map. |
| `lib/ui/network/world_tiles.dart` | 50 | Loads map imagery and projects and clips tiles for the current pan, zoom and screen scale. |

## Orbit screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/orbit/orbit_launch.dart` | 24 | Renders launch transitions and connects their animation lifecycle to navigation. |
| `lib/ui/orbit/orbit_motion.dart` | 21 | Controls scene tickers, movement and animation timing. |
| `lib/ui/orbit/orbit_scene.dart` | 60 | Paints and animates the orbital scene, including layers and assets. |
| `lib/ui/orbit/orbit_shore.dart` | 9 | Draws the shoreline scene, textures and motion. |

## People screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/people/add_friend_drawer.dart` | 66 | Collects typed names, invokes account lookup and renders the core’s invitation and introduction options. |
| `lib/ui/people/add_me.dart` | 27 | Shows add-link explanations and confirmation dialogs, then dispatches the requested friend or referral action. |
| `lib/ui/people/blocking.dart` | 47 | Presents block choices and obtains the phone’s blocked number list from the SMS adapter. |
| `lib/ui/people/contact_views.dart` | 85 | Draws the contact groups, account routes, search highlights and filters chosen by the core. |
| `lib/ui/people/contacts.dart` | 40 | Binds search, contact lists and selected routes to conversation navigation and long-press menus. |
| `lib/ui/people/identity_ui.dart` | 29 | Displays account key labels and proof results and invokes the host identity interface only on explicit user action. |
| `lib/ui/people/introductions_ui.dart` | 49 | Presents the ordered introduction inbox, recipient search, private review form and response actions. |
| `lib/ui/people/invite_people.dart` | 114 | Reads device contacts, draws the core’s grouped candidates and invokes confirmed app, text or share actions. |
| `lib/ui/people/me.dart` | 166 | Displays account links and watch rows, observes device SMS events and hands checked input to the account controller. |
| `lib/ui/people/name_on_monad.dart` | 16 | Renders the username status pill, help text and account navigation. |
| `lib/ui/people/name_watch_words.dart` | 6 | Supplies translated notifications about changes to a watched name. |
| `lib/ui/people/new_group.dart` | 14 | Keeps selected checkboxes in step with core membership and opens the created group. |
| `lib/ui/people/own_links_ui.dart` | 8 | Displays link limits and editable fields and forwards the retained link list to account storage. |
| `lib/ui/people/people_lookup.dart` | 36 | Connects core-selected directory services to live account handles, results, confirmation dialogs and navigation. |
| `lib/ui/people/person_light.dart` | 48 | Samples and paints avatar lighting, shader textures and motion. |
| `lib/ui/people/person_reach.dart` | 31 | Resolves phone and network handles and opens the route after the core checks that the account still matches. |
| `lib/ui/people/photo_stack.dart` | 26 | Measures and paints overlapping profile photos and handles viewer navigation. |
| `lib/ui/people/picture_crop.dart` | 20 | Converts pan and zoom gestures into image crop coordinates and paints the preview. |
| `lib/ui/people/profile.dart` | 88 | Binds account fields, picture picker and profile preview to core validation and picture size limits. |
| `lib/ui/people/profile_bubble.dart` | 78 | Displays the profile popover, appearance controls and committed status edits. |
| `lib/ui/people/profile_card.dart` | 215 | Resolves typed profile subjects to running account, room and contact handles, then renders their card and actions. |
| `lib/ui/people/profile_island.dart` | 59 | Handles focus, popover visibility, transient notices and status-field synchronization. |
| `lib/ui/people/profile_panorama.dart` | 5 | Positions cover art and profile actions in the expanded card. |
| `lib/ui/people/referral_page.dart` | 61 | Renders the core’s claim outcome, progress rows and reward labels and invokes clipboard, sharing and navigation controls. |
| `lib/ui/people/souls.dart` | 63 | Draws the animated balance, gift notices and access explanations and observes account changes. |
| `lib/ui/people/souls_send.dart` | 69 | Displays amount errors and confirmation and invokes the existing wallet adapter on user input. |
| `lib/ui/people/special_badges.dart` | 30 | Maps badge IDs to artwork and translated descriptions and notifies widgets when the observed snapshot changes. |
| `lib/ui/people/standing.dart` | 8 | Paints the selected faces, transition effects and overflow count within the available width. |
| `lib/ui/people/username_editor.dart` | 21 | Holds the username text controller and presents the core’s validation outcomes and save action. |
| `lib/ui/people/username_friends.dart` | 24 | Renders incoming requests, friends and introduction controls with localized action text. |
| `lib/ui/people/username_prompt.dart` | 20 | Presents the reminder when requested by the core, keeps field focus and records dismissal through app preferences. |
| `lib/ui/people/verified_badge.dart` | 3 | Paints the verified mark and its explanatory tooltip. |
| `lib/ui/people/vouches_ui.dart` | 42 | Displays vouches, confirmation sheets, copy actions and progress for account requests. |
| `lib/ui/people/your_callsign.dart` | 57 | Plays and animates a callsign, handles keyboard and pointer input and shows the history returned by the core. |

## Plugins page screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/plugins_page/catalog_art.dart` | 6 | Paints catalog artwork and handles canvas invalidation. |
| `lib/ui/plugins_page/market_parts.dart` | 34 | Defines shared marketplace controls and responsive spacing. |
| `lib/ui/plugins_page/plugin_art.dart` | 15 | Renders plugin icons, color contrast and fallback network marks. |
| `lib/ui/plugins_page/plugin_cards.dart` | 37 | Draws plugin cards, labels, status words and loading placeholders. |
| `lib/ui/plugins_page/plugin_detail.dart` | 142 | Draws the package page and consent actions, holds pending image reads and decodes approved screenshots. |
| `lib/ui/plugins_page/plugin_sync_row.dart` | 29 | Renders connection and sync status and forwards the person’s visibility and rename choices. |
| `lib/ui/plugins_page/plugins_band.dart` | 7 | Lays out recommendation tiles for narrow and wide screens. |
| `lib/ui/plugins_page/plugins_page.dart` | 226 | Hosts search and navigation, resolves plugin handles and maps core shelf actions to app callbacks. |
| `lib/ui/plugins_page/spotlight.dart` | 16 | Draws featured artwork and recommendation card layouts. |

## Settings screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/settings/agents_pane.dart` | 39 | Hosts the agent setup form and scope picker and displays the account’s connection details. |
| `lib/ui/settings/api_pane.dart` | 23 | Shows API methods and examples, collects explicit confirmation and displays execution results. |
| `lib/ui/settings/export_ui.dart` | 23 | Owns export file selection and save or share callbacks. |
| `lib/ui/settings/feedback_screen.dart` | 46 | Hosts the feedback form, attachment picker and platform submission progress. |
| `lib/ui/settings/feedback_tab.dart` | 9 | Listens to app changes and draws the feedback affordance from its timing plan. |
| `lib/ui/settings/performance_row.dart` | 53 | Paints performance traces and links the profile log and clipboard actions. |
| `lib/ui/settings/settings.dart` | 127 | Handles search, pane navigation, focus restoration and narrow or wide layouts. |
| `lib/ui/settings/settings_appearance.dart` | 36 | Draws theme and appearance controls and applies preview changes. |
| `lib/ui/settings/settings_model.dart` | 125 | Keeps live platform read handles, listeners and widget invalidation snapshots for settings summaries. |
| `lib/ui/settings/settings_notifications.dart` | 28 | Hosts platform permission, notification and bubble controls. |
| `lib/ui/settings/settings_panes.dart` | 195 | Defines section wording and icons and maps core visibility and order to platform settings controls. |
| `lib/ui/settings/settings_profile.dart` | 3 | Renders profile controls and links account and identity pages. |
| `lib/ui/settings/settings_shortcuts.dart` | 35 | Captures physical key events and displays shortcut bindings and reset controls. |
| `lib/ui/settings/settings_sound_previews.dart` | 10 | Draws sound samples and forwards preview button actions to playback handles. |
| `lib/ui/settings/sync_watch.dart` | 30 | Observes network and frame timings, draws the sync overlay and owns the display timer. |
| `lib/ui/settings/test_status_pane.dart` | 64 | Renders test progress, elapsed-time labels and status charts. |

## Shell screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/shell/drawer_head.dart` | 9 | Draws account and navigation controls in the drawer header. |
| `lib/ui/shell/launch_gate.dart` | 16 | Mounts the first usable frame and animates the splash handoff. |
| `lib/ui/shell/nav_bar.dart` | 55 | Measures the dock and handles taps, holds, keyboard focus and animated navigation affordances. |
| `lib/ui/shell/nav_history.dart` | 21 | Attaches live page and route objects to the selected history positions and notifies Flutter listeners. |
| `lib/ui/shell/nav_rail.dart` | 58 | Builds the responsive rail, links taps and drag targets to navigation and draws badges, menus and open folders. |
| `lib/ui/shell/nav_style.dart` | 2 | Supplies the icon, description and visible label for each navigation appearance. |
| `lib/ui/shell/rail_folders.dart` | 41 | Measures drag zones and paints the folder counters, menu entries and accessible drop targets selected by Rust. |
| `lib/ui/shell/rail_order.dart` | 2 | Observes saved rail snapshots and forwards reorder commands to the running core. |
| `lib/ui/shell/required_version_gate.dart` | 27 | Renders the required upgrade screen, progress and retry controls and opens platform update actions. |
| `lib/ui/shell/shell.dart` | 751 | Owns route and widget lifetimes, window panes, overlays, keyboard focus, app lifecycle subscriptions and platform launch effects. |
| `lib/ui/shell/sidebar_group_folding.dart` | 0 | Reads and writes the current device preference using namespaced keys from Rust. |
| `lib/ui/shell/sidebar_thread.dart` | 19 | Draws the thread row and its branch geometry. |
| `lib/ui/shell/sidebar_typing.dart` | 11 | Observes live typing state and paints the sidebar cue. |
| `lib/ui/shell/sidebar_voice.dart` | 16 | Draws live call participants and their microphone indicators beside a space. |
| `lib/ui/shell/split_handle.dart` | 7 | Tracks pointer drags and accessibility adjustments for the split pane width. |
| `lib/ui/shell/update_banner.dart` | 48 | Renders version and progress feedback and opens the platform update or restart action. |
| `lib/ui/shell/whats_new.dart` | 44 | Displays release notes, scroll controls and the introductory dialog. |
| `lib/ui/shell/whole_window.dart` | 8 | Enters and leaves platform full screen and restores system window controls. |
| `lib/ui/shell/window_chrome.dart` | 53 | Handles native window controls, title dragging and double-click hit testing. |
| `lib/ui/shell/window_title.dart` | 12 | Collects visible page names after each frame and notifies the desktop title bar of the selected name. |

## Shop screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/shop/shop_browser.dart` | 66 | Maps available pieces to local artwork and handles the selected collection, carousel and purchase dialogs. |
| `lib/ui/shop/shop_fitting_room.dart` | 30 | Draws wearable previews and price summaries and forwards explicit checkout confirmation. |
| `lib/ui/shop/shop_page.dart` | 82 | Shows catalog names, level previews, confirmation sheets and purchase result messages. |

## Space designs screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/space_designs/call_plugins.dart` | 25 | Resolves live plugin widgets, layout slots and callbacks for the selected call banners and actions. |
| `lib/ui/space_designs/space_design.dart` | 140 | Connects live media and room handles to the call view model and installs controls, route listeners and screen surfaces. |
| `lib/ui/space_designs/telegram.dart` | 95 | Measures responsive call layouts and draws the participant grid, overlays, media tiles and dock. |

## Spaces screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/spaces/automod_screens.dart` | 75 | Owns review room subscriptions and displays held messages, reviewer feedback, model selectors and rule editors. |
| `lib/ui/spaces/community_dashboard.dart` | 18 | Renders community statistics and opens management pages. |
| `lib/ui/spaces/held_space.dart` | 7 | Acquires and releases the room handle for the current widget, ignoring stale completions after disposal. |
| `lib/ui/spaces/open_space_chat.dart` | 20 | Listens to room events and schedules bubble updates and opacity changes using the floor snapshots. |
| `lib/ui/spaces/open_space_view.dart` | 104 | Converts keyboard and pointer input to floor movement and draws people, groups, chat, invitations and name fields. |
| `lib/ui/spaces/plugin_note_card.dart` | 21 | Invokes the selected plugin card renderer and displays its artwork and fallback wording. |
| `lib/ui/spaces/sidebar_space.dart` | 3 | Renders the selected state, icon and unread information for each space. |
| `lib/ui/spaces/space_chat_files.dart` | 67 | Holds attachment previews and decoders, draws upload progress and opens the available file and retry actions. |
| `lib/ui/spaces/space_groups_ui.dart` | 9 | Renders group headings and name and move dialogs and applies the selected space group action. |
| `lib/ui/spaces/space_invite.dart` | 8 | Presents the invitation and routes sharing to a composer or the native share sheet. |
| `lib/ui/spaces/space_thread.dart` | 23 | Owns the thread scroll position, edit focus, live room listeners and reply widgets. |

## Tldr screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/tldr/home_widgets.dart` | 119 | Retains Android widget channels, ordered platform writes and fresh navigation handles. Runs the core’s cold-start schedule and checks live handles after awaits. |
| `lib/ui/tldr/tldr_activity.dart` | 44 | Owns the local model request, cancellation token and cached answer handles. Draws the activity graph and its time labels. |
| `lib/ui/tldr/tldr_dashboard.dart` | 234 | Connects day and week listeners to core-selected cards and actions. Owns focus, keyboard drafts, navigation, read tick animation and translated status captions. |
| `lib/ui/tldr/tldr_editor.dart` | 65 | Converts measured widget sizes and pointer movement to grid coordinates, scrolls drag targets into view and displays the core’s move and resize actions. |
| `lib/ui/tldr/tldr_extras.dart` | 127 | Collects live room, device draft and reminder handles for core selection. Resolves visible row labels and checks that a tapped draft handle is still current. |
| `lib/ui/tldr/tldr_front_page.dart` | 56 | Fits core-ranked stories into measured columns or a list, breaks headlines using font metrics and runs the opening transition after the core’s delay. |
| `lib/ui/tldr/tldr_moments.dart` | 61 | Holds subscriptions and transcript read futures. Tests current file and playback handles, paints the selected speakers and routes topic and recording taps. |
| `lib/ui/tldr/tldr_plots.dart` | 19 | Lays out chart pages, draws axes, labels and touch targets, and handles focus and pointer movement. |
| `lib/ui/tldr/tldr_projection.dart` | 32 | Caches in-flight reads by object identity, sends the core’s chosen slots and reconnects event positions with live message handles. |
| `lib/ui/tldr/tldr_settings.dart` | 41 | Binds the core’s source and search results to localized labels, temporary checkbox selections and text field controllers. |
| `lib/ui/tldr/tldr_sources.dart` | 7 | Shows the ordered source list and tracks local checkbox edits until the drawer applies them. |
| `lib/ui/tldr/tldr_visuals.dart` | 67 | Draws core-ordered plot marks, labels, initials and time axes, lays them out by page and opens their live destinations. |
| `lib/ui/tldr/tldr_week_view.dart` | 54 | Draws summary progress and translated status from the core’s totals, keeps the expanded row and opens message details. |
| `lib/ui/tldr/tldr_widgets.dart` | 26 | Draws the unread ring from core totals, fits conversation rows and connects scheduled items to their platform handlers. |

## Wallet screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/wallet/coin_icon.dart` | 6 | Paints currency marks. |
| `lib/ui/wallet/engraved.dart` | 20 | Paints and animates engraved card surfaces. |
| `lib/ui/wallet/own_approve.dart` | 22 | Shows the wallet approval sheet and returns the person’s decision. |
| `lib/ui/wallet/stardust_guide.dart` | 34 | Displays the guided setup flow and attaches wallet status listeners. |
| `lib/ui/wallet/stardust_links.dart` | 10 | Draws abbreviated identifiers and opens the selected explorer link. |
| `lib/ui/wallet/stardust_move.dart` | 35 | Binds amount fields and wallet reads to core limits and displays the voucher list and confirmation controls. |
| `lib/ui/wallet/stardust_onchain.dart` | 24 | Renders wallet linkage state and approval prompts and owns wallet listeners. |
| `lib/ui/wallet/stardust_pass.dart` | 54 | Animates the pass and handles clipboard feedback. |
| `lib/ui/wallet/tips_ui.dart` | 50 | Draws tipping controls, receipt names and amount hints and hands user choices to wallet adapters. |
| `lib/ui/wallet/wallet_cards.dart` | 77 | Binds payment markers from the core to visible cards and the wallet’s open, request and share callbacks. |
| `lib/ui/wallet/wallet_home.dart` | 155 | Displays core-selected asset and account choices, owns balance observation and hosts approval prompts. |
| `lib/ui/wallet/wallet_icons.dart` | 2 | Provides wallet icon artwork. |
| `lib/ui/wallet/wallet_panel.dart` | 51 | Hosts the balance panel and its refresh and detail controls. |
| `lib/ui/wallet/wallet_request.dart` | 38 | Hosts recipient and amount controls and displays core-validated payment request previews. |
| `lib/ui/wallet/wallet_screen.dart` | 77 | Hosts account pages, browser requests and wallet permission dialogs. |
| `lib/ui/wallet/wallet_send.dart` | 61 | Binds the core’s asset, amount and consent results to entry fields and wallet approval controls. |

## Work screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/work/work_card.dart` | 11 | Draws a work item, status pills and expansion controls. |
| `lib/ui/work/work_details.dart` | 74 | Displays permitted work-item actions and fields and owns editable text and confirmation prompts. |
| `lib/ui/work/work_embed.dart` | 22 | Connects requested work readers and listeners to the core’s chosen preview widgets and fallback link cards. |
| `lib/ui/work/work_ledger.dart` | 22 | Paints grouped work rows and tracks which entries are expanded. |
| `lib/ui/work/work_parts.dart` | 25 | Defines work-card labels, icons, bar charts and picture layouts. |
| `lib/ui/work/work_prefs.dart` | 1 | Passes preference values between the app store and core. |
| `lib/ui/work/work_runs.dart` | 12 | Maps grouped work posts to local message and attachment handles. |
| `lib/ui/work/work_settings.dart` | 36 | Hosts account token and service setup forms, previews and external browser callbacks. |
| `lib/ui/work/work_source.dart` | 20 | Adapts app, GitHub and circle account readers to the work-card host. |
| `lib/ui/work/work_watch.dart` | 28 | Owns asynchronous read handles and refresh timers and drops callbacks for stale sources. |

## Workspace screens

| File | Count | Remaining Dart responsibilities |
| --- | ---: | --- |
| `lib/ui/workspace/arrange_channels.dart` | 9 | Binds core-selected channel groups to drag handles and rename controls. |
| `lib/ui/workspace/discord_thread_actions.dart` | 45 | Owns thread creation and reopening prompts and guards navigation against account changes. |
| `lib/ui/workspace/discord_voice_rows.dart` | 37 | Renders voice participants and connects join and leave actions to call handles. |
| `lib/ui/workspace/workspace_collections.dart` | 69 | Hosts collection edit forms and maps captured workspace references to destinations. |
| `lib/ui/workspace/workspace_pages.dart` | 281 | Renders core-selected channel and activity rows, adapts provider references and owns search controllers and read handles. |
| `lib/ui/workspace/workspace_screen.dart` | 200 | Draws the sidebar, binds move destinations to drag gestures and menus, and tracks expanded groups. |
| `lib/ui/workspace/workspace_tools.dart` | 47 | Binds eligible forms and pin targets to widgets and verifies active account handles before using a grant. |
